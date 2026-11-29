import Foundation

/// The snapshot's parsed files. The catalogue is required; the Steam caches are optional.
struct SnapshotData: Sendable {
    var catalogue: CompatibilityCatalogue
    var steamMods: WineSkyveSteamMods?
    var dlcNames: [UInt32: String]
}

/// The compatibility files in the app's storage folder, `<storage>/Compatibility/Snapshot/`: the
/// files copied from Wine Skyve's folder, byte for byte, with `Import.json`, when and where they
/// were imported from. The folder is replaced whole, so the files and their import date always
/// match. Steam's item details are the one copy in ``SteamDetailsStore``.
///
/// Every write goes through the ``WriteGate``, which allows only the app's storage folder, and
/// replaces the old folder atomically.
struct CompatibilityStore {
    var storage: URL?

    private var folder: URL? { storage?.appending(path: "Compatibility", directoryHint: .isDirectory) }
    private var snapshotFolder: URL? { folder?.appending(path: "Snapshot", directoryHint: .isDirectory) }
    private var snapshotFile: URL? { snapshotFolder?.appending(path: Self.importRecord) }
    private static let importRecord = "Import.json"

    // MARK: Reading

    func snapshotState() -> CompatibilitySnapshotState {
        guard let snapshotFile, let data = try? Data(contentsOf: snapshotFile) else { return .notImported }
        do {
            return .imported(try Self.decoder.decode(CompatibilitySnapshot.self, from: data))
        } catch {
            return .unreadable("\(error)")
        }
    }

    /// The imported files, `nil` when there is no snapshot or its catalogue can't be read.
    func snapshotData() -> SnapshotData? {
        guard snapshotState().snapshot != nil, let snapshotFolder else { return nil }
        func read(_ file: WineSkyveFolder.CompatibilityFile) -> Data? {
            try? Data(contentsOf: snapshotFolder.appending(path: file.rawValue))
        }
        guard let catalogue = read(.catalogue).flatMap({ try? CompatibilityCatalogue(json: $0) }) else { return nil }
        return SnapshotData(
            catalogue: catalogue,
            steamMods: read(.steamMods).flatMap { try? WineSkyveSteamMods(json: $0) },
            dlcNames: read(.steamDLCs).flatMap { try? WineSkyveSteamDLCs(json: $0) }?.names ?? [:]
        )
    }

    /// Each bottle user's folder that holds a catalogue, with the catalogue's modification
    /// date, newest first.
    static func catalogueFolders(in bottles: URL?) -> [(folder: WineSkyveFolder, modified: Date?)] {
        guard let bottles else { return [] }
        return WineSkyveFolder.all(in: bottles).compactMap { folder in
            let catalogue = folder.file(.catalogue)
            guard FileManager.default.fileExists(atPath: catalogue.path(percentEncoded: false)) else { return nil }
            return (folder, try? catalogue.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        }
        .sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
    }

    // MARK: Writing

    /// Copies the newest catalogue, and the Steam caches beside it, into `Snapshot/`. The old
    /// snapshot stays until the new one is complete.
    func importSnapshot(from bottles: URL?, now: Date, gate: WriteGate) throws(CompatibilityImportError) -> CompatibilitySnapshot {
        guard let folder, let snapshotFolder else { throw .noAppStorage }
        guard let (source, modified) = Self.catalogueFolders(in: bottles).first else { throw .noWineSkyveCatalogue }

        let catalogueData: Data
        let catalogue: CompatibilityCatalogue
        do {
            catalogueData = try Data(contentsOf: source.file(.catalogue))
            catalogue = try CompatibilityCatalogue(json: catalogueData)
        } catch {
            throw .unreadableCatalogue("\(error)")
        }
        let snapshot = CompatibilitySnapshot(
            importedAt: now,
            bottle: source.bottle,
            user: source.user,
            catalogueDate: modified,
            packageCount: catalogue.packages.count
        )

        let staging = folder.appending(path: ".Snapshot-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try gate.authorizeAppStorageWrite(to: staging, in: storage)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for file in WineSkyveFolder.CompatibilityFile.allCases {
                let data = file == .catalogue ? catalogueData : try? Data(contentsOf: source.file(file))
                try data?.write(to: staging.appending(path: file.rawValue))
            }
            try Self.encoder.encode(snapshot).write(to: staging.appending(path: Self.importRecord))
            try gate.authorizeAppStorageWrite(to: snapshotFolder, in: storage)
            if FileManager.default.fileExists(atPath: snapshotFolder.path(percentEncoded: false)) {
                _ = try FileManager.default.replaceItemAt(snapshotFolder, withItemAt: staging)
            } else {
                try FileManager.default.moveItem(at: staging, to: snapshotFolder)
            }
        } catch {
            try? gate.removeFromAppStorage(staging, in: storage)
            throw .writeFailed("\(error)")
        }
        return snapshot
    }

    /// Dates are stored as Foundation's own number, so they read back exactly.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
}
