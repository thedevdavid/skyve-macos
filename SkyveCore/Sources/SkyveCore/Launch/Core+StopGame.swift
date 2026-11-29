import AppKit

extension Core {
    /// The game's bundle identifier.
    static let gameBundleIdentifier = "com.ColossalOrder.CitiesSkylines"

    /// Asks every running copy of the game to quit, as Skyve's launch button does while the
    /// game runs. Skyve kills the process; this asks it to quit, as the Dock's Quit does, so
    /// the game shuts down normally. Returns whether a running game was asked.
    @discardableResult
    @MainActor
    public func stopGame() -> Bool {
        let games = NSRunningApplication.runningApplications(withBundleIdentifier: Self.gameBundleIdentifier)
        for game in games { game.terminate() }
        return !games.isEmpty
    }
}
