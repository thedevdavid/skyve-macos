import Foundation

/// How much disk space the game's files take, split as Skyve's dashboard splits it.
public struct DiskUsage: Sendable, Equatable {
    /// The `Saves/` folder of the **Game data folder**.
    public var saves: Int64
    /// The `Addons/` folder of the **Game data folder**: local mods, assets, maps and styles.
    public var addons: Int64
    /// The **Workshop folder**.
    public var workshop: Int64
    /// Everything else in the **Game data folder**, the **Skyve folder** included.
    public var other: Int64

    /// Everything above together. The game install isn't counted, as in Skyve.
    public var total: Int64 { saves + addons + workshop + other }
}

extension Core {
    /// Adds up the sizes of the files in the **Game data folder** and the **Workshop folder**,
    /// as Skyve's disk status does: every file's length. Symbolic links aren't followed, and a
    /// folder that can't be read counts as empty. A cancelled task stops the walk early, with
    /// what it counted so far.
    public func diskUsage() async -> DiskUsage {
        var usage = DiskUsage(saves: 0, addons: 0, workshop: 0, other: 0)
        Self.forEachFile(in: roots.gameData) { relativePath, size in
            switch relativePath.first {
            case "Saves": usage.saves += size
            case "Addons": usage.addons += size
            default: usage.other += size
            }
        }
        Self.forEachFile(in: roots.workshop) { _, size in usage.workshop += size }
        return usage
    }

    /// Calls `body` with each regular file's path components below `folder` and its length.
    private static func forEachFile(in folder: URL, _ body: ([String], Int64) -> Void) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        let base = folder.standardizedFileURL.pathComponents.count
        guard let files = FileManager.default.enumerator(at: folder.standardizedFileURL, includingPropertiesForKeys: keys) else { return }
        for case let file as URL in files {
            if Task.isCancelled { return }
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            body(Array(file.standardizedFileURL.pathComponents.dropFirst(base)), Int64(values.fileSize ?? 0))
        }
    }
}
