import Foundation
import Synchronization

/// Shares one coexistence pipeline, one **Skyve folder** watcher and one process watcher,
/// among every ``Core/coexistenceUpdates()`` stream of one core. The ``WriteGate`` holds the
/// one instance, so every copy of the core shares it.
///
/// The first stream starts the pipeline and the last one to end stops it. A stream that starts
/// while it runs gets the latest state at once, then each change.
final class CoexistenceBroadcast: Sendable {
    private struct State {
        var listeners: [UUID: AsyncStream<Coexistence>.Continuation] = [:]
        var latest: Coexistence?
        var pipeline: Task<Void, Never>?
        /// Which pipeline may publish, so a stopped one can't leave a stale state behind.
        var generation = 0
    }

    private let state = Mutex(State())

    /// A stream of the shared states, starting the pipeline from `source` when none runs.
    /// `source` subscribes during this call, so nothing that changes after it is missed.
    func stream(source: @Sendable () -> AsyncStream<Coexistence>) -> AsyncStream<Coexistence> {
        let (stream, continuation) = AsyncStream.makeStream(of: Coexistence.self)
        let id = UUID()
        // The watchers are set up outside the lock. When another stream started the pipeline
        // meanwhile, these are released unused, which stops them. When the pipeline stopped
        // meanwhile, it looks again.
        var registered = false
        while !registered {
            let states = state.withLock { $0.pipeline == nil } ? source() : nil
            registered = state.withLock { state in
                if state.pipeline == nil {
                    guard let states else { return false }
                    state.generation += 1
                    let generation = state.generation
                    // The pipeline holds the broadcast until the last stream ends and cancels it.
                    state.pipeline = Task {
                        for await coexistence in states {
                            self.publish(coexistence, generation: generation)
                        }
                        self.finish(generation: generation)
                    }
                }
                state.listeners[id] = continuation
                if let latest = state.latest { continuation.yield(latest) }
                return true
            }
        }
        continuation.onTermination = { _ in self.remove(id) }
        return stream
    }

    private func publish(_ coexistence: Coexistence, generation: Int) {
        let listeners = state.withLock { state -> [AsyncStream<Coexistence>.Continuation] in
            guard state.generation == generation else { return [] }
            state.latest = coexistence
            return Array(state.listeners.values)
        }
        for listener in listeners { listener.yield(coexistence) }
    }

    /// The pipeline ended by itself, so every stream ends too.
    private func finish(generation: Int) {
        let listeners = state.withLock { state -> [AsyncStream<Coexistence>.Continuation] in
            guard state.generation == generation else { return [] }
            defer { state = State(generation: state.generation) }
            return Array(state.listeners.values)
        }
        for listener in listeners { listener.finish() }
    }

    private func remove(_ id: UUID) {
        let stopped = state.withLock { state -> Task<Void, Never>? in
            state.listeners.removeValue(forKey: id)
            guard state.listeners.isEmpty, let pipeline = state.pipeline else { return nil }
            state = State(generation: state.generation + 1)
            return pipeline
        }
        stopped?.cancel()
    }
}
