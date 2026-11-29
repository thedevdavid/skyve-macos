/// Whether the game and Skyve.exe are running, and why the app is in **Read-only mode**.
public struct Coexistence: Sendable, Equatable {
    public var processes: RunningProcesses
    /// Why writes are refused, or `nil` when they are allowed.
    public var readOnlyReason: ReadOnlyReason?
}

extension Core {
    /// The coexistence state, read fresh from the process probe.
    public func coexistence() async -> Coexistence {
        coexistence(with: await processProbe.runningProcesses())
    }

    /// Yields the current coexistence state, then a new one each time it changes.
    ///
    /// It follows the probe's start and quit notifications. Wine's Skyve.exe is not announced
    /// when it starts, so a change in the **Skyve folder** also makes the probe look again, as
    /// does a change of the ``WritePolicy``.
    ///
    /// Every stream of one core shares one Skyve folder watcher and one process watcher. A
    /// stream that starts while another runs gets the latest state at once.
    public func coexistenceUpdates() -> AsyncStream<Coexistence> {
        writeGate.coexistenceBroadcast.stream { coexistencePipeline() }
    }

    /// The one pipeline behind ``coexistenceUpdates()``: the probe's updates, rechecked on each
    /// Skyve folder change, and the last ones again on each ``WritePolicy`` change, with repeats
    /// dropped.
    private func coexistencePipeline() -> AsyncStream<Coexistence> {
        enum Event { case processes(RunningProcesses), policyChanged }
        let recheck = skyveFolderChanges().map { _ in () }
        let processUpdates = processProbe.processUpdates(recheckingOn: recheck)
        let policyChanges = writeGate.policySwitch.changes()
        let (events, event) = AsyncStream.makeStream(of: Event.self)
        // The pipeline ends when the probe's updates do; cancelling the feed ends both.
        let feeding = Task {
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await processes in processUpdates { event.yield(.processes(processes)) } }
                group.addTask { for await _ in policyChanges { event.yield(.policyChanged) } }
                await group.next()
                group.cancelAll()
            }
            event.finish()
        }
        let (stream, continuation) = AsyncStream.makeStream(of: Coexistence.self)
        let task = Task {
            var processes: RunningProcesses?
            var last: Coexistence?
            for await next in events {
                if case .processes(let running) = next { processes = running }
                guard let processes else { continue }
                let state = coexistence(with: processes)
                guard state != last else { continue }
                last = state
                continuation.yield(state)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            feeding.cancel()
            task.cancel()
        }
        return stream
    }

    private func coexistence(with processes: RunningProcesses) -> Coexistence {
        Coexistence(processes: processes, readOnlyReason: writeGate.readOnlyReason(while: processes))
    }
}
