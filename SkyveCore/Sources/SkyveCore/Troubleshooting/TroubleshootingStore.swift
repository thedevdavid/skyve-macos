import Foundation

/// The **Troubleshooting session** record, `Troubleshooting/Session.json` in the app's own
/// storage folder, so a session survives a restart. Only this app writes it, through the
/// ``WriteGate``'s app-storage check.
struct TroubleshootingStore {
    var storage: URL?

    /// The file's path inside the app's storage folder.
    static let relativePath = "Troubleshooting/Session.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    func read() -> TroubleshootingSession? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(TroubleshootingSession.self, from: data)
    }

    func save(_ session: TroubleshootingSession, gate: WriteGate) throws {
        guard let file else { throw OutsideAppStorage(file: URL(filePath: Self.relativePath)) }
        // The default date strategy, unlike `.iso8601`, keeps the start date exact across a restart.
        try gate.writeJSONToAppStorage(session, at: file, in: storage)
    }

    func clear(gate: WriteGate) throws {
        guard let file else { return }
        try gate.removeFromAppStorage(file, in: storage)
    }
}
