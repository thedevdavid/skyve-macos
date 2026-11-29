import Foundation

/// The hashes of the imported Unity build's two players.
struct DevelopmentPlayerRecord: Codable, Equatable {
    var normalSHA256: String
    var developmentSHA256: String
}

/// The imported development player and its record, in `UnityProfiler/` in the app's storage.
/// A record that doesn't decode, or a player that doesn't match it, reads as none imported.
struct DevelopmentPlayerStore {
    var storage: URL?

    private var folder: URL? { storage?.appending(path: "UnityProfiler", directoryHint: .isDirectory) }
    private var recordFile: URL? { folder?.appending(path: "Record.json") }
    private var playerFile: URL? { folder?.appending(path: "UnityPlayer") }

    func record() -> DevelopmentPlayerRecord? {
        guard let recordFile, let data = FileManager.default.contents(atPath: recordFile.path(percentEncoded: false)) else { return nil }
        return try? JSONDecoder().decode(DevelopmentPlayerRecord.self, from: data)
    }

    func player() -> Data? {
        playerFile.flatMap { FileManager.default.contents(atPath: $0.path(percentEncoded: false)) }
    }

    /// Writes the player, then its record, so a record never names a player that isn't there.
    func save(_ record: DevelopmentPlayerRecord, player: Data, gate: WriteGate) throws {
        guard let recordFile, let playerFile else { throw OutsideAppStorage(file: URL(filePath: "UnityProfiler/Record.json")) }
        try gate.writeToAppStorage(player, at: playerFile, in: storage)
        try gate.writeJSONToAppStorage(record, at: recordFile, in: storage)
    }
}
