/// Answers whether the game or a Skyve.exe process is running, and says when that changes.
///
/// The app passes ``SystemProcessProbe``; tests pass a fake.
public protocol ProcessProbe: Sendable {
    /// What is running right now, read fresh from the process table.
    func runningProcesses() async -> RunningProcesses

    /// Yields what is running now, then again each time the game or Skyve.exe starts or quits,
    /// as far as the system announces it. It never polls. Each element of `recheck` makes it
    /// read the process table again, for starts the system doesn't announce.
    func processUpdates(recheckingOn recheck: some AsyncSequence<Void, Never> & Sendable) -> AsyncStream<RunningProcesses>
}

/// What the ``ProcessProbe`` reports about the game and Skyve.exe.
public struct RunningProcesses: Sendable, Hashable {
    /// Whether the game's own `Cities` process is running.
    public var isGameRunning: Bool
    /// Whether a Wine process whose arguments contain `Skyve.exe` is running.
    public var isSkyveRunning: Bool

    public init(isGameRunning: Bool, isSkyveRunning: Bool) {
        self.isGameRunning = isGameRunning
        self.isSkyveRunning = isSkyveRunning
    }
}
