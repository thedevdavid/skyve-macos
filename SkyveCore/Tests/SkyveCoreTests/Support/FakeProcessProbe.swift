import SkyveCore
import Synchronization

/// A process probe whose answers the test sets. Tests never read the real process table.
final class FakeProcessProbe: ProcessProbe {
    private struct State {
        var processes: RunningProcesses
        var continuations: [Int: AsyncStream<RunningProcesses>.Continuation] = [:]
        var nextID = 0
        /// What starts silently once ``readsBeforeStart`` reaches zero.
        var silentStart: RunningProcesses?
        var readsBeforeStart = 0
    }

    private let state: Mutex<State>

    init(gameRunning: Bool = false, skyveRunning: Bool = false) {
        state = Mutex(State(processes: RunningProcesses(isGameRunning: gameRunning, isSkyveRunning: skyveRunning)))
    }

    /// Changes the answers. With `notify` false the probe stays silent, like a process that
    /// starts without a system notification, so only a fresh look at the process table sees it.
    func set(gameRunning: Bool, skyveRunning: Bool, notify: Bool = true) {
        let processes = RunningProcesses(isGameRunning: gameRunning, isSkyveRunning: skyveRunning)
        let continuations = state.withLock { state in
            state.processes = processes
            return Array(state.continuations.values)
        }
        guard notify else { return }
        for continuation in continuations { continuation.yield(processes) }
    }

    /// Makes the game or Skyve.exe start silently once `reads` more reads of the process table
    /// have answered, so a later read, such as the write gate's own check, sees it running.
    func start(game: Bool = false, skyve: Bool = false, afterReads reads: Int) {
        state.withLock { state in
            state.silentStart = RunningProcesses(isGameRunning: game, isSkyveRunning: skyve)
            state.readsBeforeStart = reads
        }
    }

    func runningProcesses() async -> RunningProcesses {
        state.withLock { state in
            if let start = state.silentStart {
                if state.readsBeforeStart == 0 {
                    state.processes.isGameRunning = state.processes.isGameRunning || start.isGameRunning
                    state.processes.isSkyveRunning = state.processes.isSkyveRunning || start.isSkyveRunning
                    state.silentStart = nil
                } else {
                    state.readsBeforeStart -= 1
                }
            }
            return state.processes
        }
    }

    func processUpdates(recheckingOn recheck: some AsyncSequence<Void, Never> & Sendable) -> AsyncStream<RunningProcesses> {
        let (stream, continuation) = AsyncStream.makeStream(of: RunningProcesses.self)
        let id = state.withLock { state in
            defer { state.nextID += 1 }
            state.continuations[state.nextID] = continuation
            continuation.yield(state.processes)
            return state.nextID
        }
        let rechecking = Task { [weak self] in
            for await _ in recheck {
                guard let processes = self?.state.withLock({ $0.processes }) else { return }
                continuation.yield(processes)
            }
        }
        continuation.onTermination = { [weak self] _ in
            rechecking.cancel()
            _ = self?.state.withLock { $0.continuations.removeValue(forKey: id) }
        }
        return stream
    }
}
