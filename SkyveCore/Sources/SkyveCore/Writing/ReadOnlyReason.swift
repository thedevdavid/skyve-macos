/// Why the app is in **Read-only mode**.
public enum ReadOnlyReason: Sendable, Equatable {
    /// The player turned **Read-only mode** on in Settings.
    case readOnlyModeOn
    /// A Skyve.exe process is running, so the **Single writer** rule applies.
    case skyveRunning

    /// The reason as the app shows it.
    public var message: String {
        switch self {
        case .readOnlyModeOn: "Read-only mode is on in Settings"
        case .skyveRunning: "Skyve.exe is running"
        }
    }
}
