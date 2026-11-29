import Foundation

/// Maps raw file-system event paths in the roots to typed ``Change``s.
///
/// Paths are compared as resolved, non-empty components, so `/private/var` and `/var`, or a
/// doubled separator such as `255710//<id>`, resolve to the same place.
struct WatchedPlaces: Sendable {
    private let skyveFolder: [String]
    private let gameState: [String]
    private let localMods: [String]
    private let localAssets: [String]
    private let workshop: [String]
    private let workshopRecord: [String]
    private let cupertinoReport: [String]

    init(roots: Roots) {
        let gameData = Self.components(of: roots.gameData)
        skyveFolder = gameData + ["Skyve"]
        gameState = gameData + ["userGameState.cgs"]
        localMods = gameData + ["Addons", "Mods"]
        localAssets = gameData + ["Addons", "Assets"]
        cupertinoReport = gameData + [Cupertino.dataFolderName, Cupertino.reportFileName]
        workshop = Self.components(of: roots.workshop)
        workshopRecord = Self.workshopRecord(forWorkshopFolder: workshop)
    }

    /// Steam keeps the Workshop record in the same library as the **Workshop folder**, two
    /// levels up: `steamapps/workshop/appworkshop_255710.acf` beside
    /// `steamapps/workshop/content/255710`.
    private static func workshopRecord(forWorkshopFolder workshop: [String]) -> [String] {
        workshop.dropLast(2) + ["appworkshop_255710.acf"]
    }

    /// The **Skyve folder**, for watching it alone.
    var skyveFolderPath: String { Self.path(of: skyveFolder) }

    /// The folders FSEvents watches: the Game data folder, the Workshop folder and the folder
    /// holding Steam's Workshop record. Events outside the watched places are dropped.
    var watchedPaths: [String] {
        Array(Set([gameStateFolder, workshop, Array(workshopRecord.dropLast())].map(Self.path(of:))))
    }

    private var gameStateFolder: [String] { Array(gameState.dropLast()) }

    func changes(for events: [FileEvent]) -> Set<Change> {
        var changes = Set<Change>()
        for event in events {
            if event.mustRescan { changes.insert(.rescanAll); continue }
            guard let change = change(at: Self.components(of: event.path)) else { continue }
            changes.insert(change)
            if change == .localMod(Cupertino.modFolderName) { changes.insert(.cupertino) }
        }
        return changes
    }

    private func change(at path: [String]) -> Change? {
        if path == gameState { return .gameState }
        if path == workshopRecord { return .workshopRecord }
        // FSEvents reports each file, also when the folder holding it is created or removed.
        // Cupertino's other files, such as its session sentinel, are not watched.
        if path == cupertinoReport { return .cupertino }
        if let rest = Self.remainder(of: path, under: skyveFolder), !rest.isEmpty {
            return .skyveFile(rest.joined(separator: "/"))
        }
        if let rest = Self.remainder(of: path, under: localMods), let name = rest.first {
            return .localMod(name)
        }
        if let rest = Self.remainder(of: path, under: localAssets), let name = rest.first {
            return .localAsset(name)
        }
        if let rest = Self.remainder(of: path, under: workshop), let folder = rest.first, let id = WorkshopID(folder) {
            return .workshopPackage(id)
        }
        return nil
    }

    private static func remainder(of path: [String], under folder: [String]) -> ArraySlice<String>? {
        path.starts(with: folder) ? path.dropFirst(folder.count) : nil
    }

    private static func path(of components: [String]) -> String {
        "/" + components.joined(separator: "/")
    }

    private static func components(of url: URL) -> [String] {
        components(of: url.path(percentEncoded: false))
    }

    /// The non-empty components of `path` with symbolic links resolved, as FSEvents reports
    /// them. A path that doesn't exist yet is resolved through its nearest existing folder.
    private static func components(of path: String) -> [String] {
        var parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var missing: [String] = []
        while !parts.isEmpty {
            if let resolved = realpath("/" + parts.joined(separator: "/"), nil) {
                defer { free(resolved) }
                let base = String(cString: resolved).split(separator: "/").map(String.init)
                return base + missing.reversed()
            }
            missing.append(parts.removeLast())
        }
        return missing.reversed()
    }
}
