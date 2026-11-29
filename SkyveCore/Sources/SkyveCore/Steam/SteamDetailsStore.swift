import Foundation
import Synchronization

/// Steam's public details of the Workshop items, as last fetched. The Workshop and
/// Compatibility areas read the same copy.
struct SteamDetails: Codable, Sendable, Equatable {
    /// When the last fetch was made.
    var fetchedAt: Date
    /// Every item fetched so far, at most one per **Workshop id**, from its latest fetch. Items
    /// of packages no longer installed stay until a fetch names them again; readers look items up
    /// by id, so they are never shown.
    var files: [SteamPublishedFile]
}

/// Where the core keeps the one copy of Steam's item details:
/// `<storage>/Steam/PublishedFileDetails.json` in the app's own storage folder, never in the
/// **Skyve folder** or a Steam folder. The write goes through the ``WriteGate``'s app-storage
/// check and replaces the file atomically.
struct SteamDetailsStore {
    var storage: URL?

    /// The file's path inside the app's storage folder.
    static let relativePath = "Steam/PublishedFileDetails.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    /// One save at a time in this process, so two areas refreshing at once can't each read the
    /// old file and drop what the other fetched.
    private static let saving = Mutex(())

    /// The saved details, or `nil` when none were saved or the file can't be read.
    func read() -> SteamDetails? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? Self.decoder.decode(SteamDetails.self, from: data)
    }

    /// Saves `files`, fetched at `now`, over the items they name, and keeps the other items
    /// from earlier fetches, so one area's refresh never drops what another area fetched.
    /// Returns what was saved.
    @discardableResult
    func save(_ files: [SteamPublishedFile], fetchedAt now: Date, gate: WriteGate) throws -> SteamDetails {
        guard let file else { throw SteamDetailsStoreError.noAppStorage }
        return try Self.saving.withLock { _ in
            let fetched = Set(files.map(\.id))
            let kept = (read()?.files ?? []).filter { !fetched.contains($0.id) }
            let details = SteamDetails(fetchedAt: now, files: (kept + files).sorted { $0.id < $1.id })
            // Dates are stored as Foundation's own number, the default, so they read back exactly.
            try gate.writeJSONToAppStorage(details, at: file, in: storage)
            return details
        }
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
}

/// Why Steam's item details weren't saved.
public enum SteamDetailsStoreError: Error, Equatable {
    /// The core was opened without an app storage folder.
    case noAppStorage
}
