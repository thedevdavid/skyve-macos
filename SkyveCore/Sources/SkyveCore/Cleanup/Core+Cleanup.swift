import CryptoKit
import Foundation

/// What Skyve's cleanup and cache-reset tools would remove, computed without removing
/// anything. ``Core/cleanUp(_:trash:)`` moves what it lists to the Trash.
///
/// The leftover folders and missing downloads follow Skyve's cleanup. The duplicate and unused
/// assets are this app's own rules, which Skyve has no counterpart for.
public struct CleanupPreview: Sendable, Equatable {
    /// Workshop folders of **Packages** that are no longer subscribed, by **Workshop id**.
    /// Skyve's cleanup deletes every Workshop folder the **Companion mod** doesn't report as
    /// subscribed, unless the **Subscription queue** subscribes to it. Skyve acts on that list
    /// only in the moment the Companion mod writes it; here it can be old, so a folder Steam's
    /// **Workshop record** lists is kept too, and the record stands in when the list is
    /// missing. Both are this app's own choices.
    public var leftoverFolders: [CleanupCandidate]
    /// Subscribed Workshop ids with no folder, which Skyve's cleanup downloads again.
    public var missingDownloads: [WorkshopID]
    /// Asset files stored more than once with the same name and content. This app's own rule.
    public var duplicateAssets: [DuplicateAsset]
    /// Local assets in `Addons/Assets` that no **Playset** includes. Empty when there are no
    /// playsets. This app's own rule.
    public var unusedLocalAssets: [CleanupCandidate]
    /// Caches a reset would clear, each rebuilt by whoever wrote it.
    public var caches: [CacheFile]

    /// The bytes a cleanup would free: the leftover folders, the extra copies of duplicate
    /// assets and the unused local assets. Caches are not counted.
    public var cleanupSize: Int64 {
        leftoverFolders.map(\.size).reduce(0, +)
            + duplicateAssets.map(\.removableSize).reduce(0, +)
            + unusedLocalAssets.map(\.size).reduce(0, +)
    }
}

/// A folder or file a cleanup would remove.
public struct CleanupCandidate: Sendable, Equatable, Identifiable {
    public var url: URL
    /// In bytes; for a folder, every file in it.
    public var size: Int64
    public var workshopID: WorkshopID?

    public var id: URL { url }
}

/// One asset file found at more than one path.
public struct DuplicateAsset: Sendable, Equatable, Identifiable {
    public var fileName: String
    /// The size of each copy, in bytes.
    public var size: Int64
    /// The copy that stays: the first Workshop copy, else the first copy.
    public var kept: URL
    /// The copies outside the **Workshop folder**. A Workshop copy is never removable, since
    /// its item would break and Steam would download it again.
    public var removable: [URL]

    public var removableSize: Int64 { size * Int64(removable.count) }
    public var id: URL { kept }
}

/// A cache file or folder a reset would clear.
public struct CacheFile: Sendable, Equatable, Identifiable {
    public var owner: CacheOwner
    public var url: URL
    /// In bytes; for a folder, every file in it.
    public var size: Int64

    public var id: URL { url }
}

/// Who writes a cache, and so rebuilds it after a reset.
public enum CacheOwner: Sendable, Hashable, CaseIterable {
    /// The **Companion mod**, which writes it again at the next game start.
    case companionMod
    /// This app, which fetches it again from Steam on the next refresh.
    case app
    /// Wine Skyve, in its bottle. This app never changes a bottle, so only Wine Skyve's own
    /// reset clears it.
    case wineSkyve
}

extension Core {
    /// The cleanup and cache-reset preview. Nothing is removed or written.
    public func cleanupPreview() async -> CleanupPreview {
        async let library = library()
        async let playsets = playsets()
        return CleanupScan(roots: roots, library: await library, playsets: await playsets).preview()
    }
}

struct CleanupScan {
    var roots: Roots
    var library: Library
    var playsets: Playsets

    func preview() -> CleanupPreview {
        let queue = SubscriptionQueue(skyveFolder: roots.skyveFolder)
        let subscribed = SubscribedItems(roots: roots, queue: queue)
        let workshopPackages = library.packages.filter { $0.source == .workshop }
        let installed = Set(workshopPackages.compactMap(\.steamWorkshopID))
        let queued = Set(queue.subscribing)

        let leftovers = subscribed.map { subscribed in
            workshopPackages.compactMap { package -> CleanupCandidate? in
                guard let id = package.steamWorkshopID, !subscribed.kept.contains(id), !queued.contains(id) else { return nil }
                return CleanupCandidate(url: package.folder, size: package.size, workshopID: id)
            }
        } ?? []
        let missing = subscribed?.notDownloaded(installed: installed, queue: queue) ?? []

        return CleanupPreview(
            leftoverFolders: leftovers,
            missingDownloads: missing,
            duplicateAssets: duplicateAssets(),
            unusedLocalAssets: unusedLocalAssets(),
            caches: caches()
        )
    }

    private func duplicateAssets() -> [DuplicateAsset] {
        let assets = library.packages.flatMap(\.assets)
        let workshopAssets = Set(library.packages.filter { $0.source == .workshop }.flatMap(\.assets).map(\.path))
        let candidates = Dictionary(grouping: assets) { AssetKey(fileName: $0.fileName.lowercased(), size: $0.size) }
            .values.filter { $0.count > 1 }
        return candidates.flatMap { group in
            Dictionary(grouping: group) { asset in
                (try? Data(contentsOf: URL(filePath: asset.path))).map { Data(SHA256.hash(data: $0)) }
            }
            .compactMap { digest, copies -> DuplicateAsset? in
                guard digest != nil, copies.count > 1 else { return nil }
                let workshop = copies.filter { workshopAssets.contains($0.path) }
                guard let kept = workshop.first ?? copies.first else { return nil }
                let removable = copies.filter { !workshopAssets.contains($0.path) && $0.path != kept.path }
                guard !removable.isEmpty else { return nil }
                return DuplicateAsset(
                    fileName: kept.fileName,
                    size: kept.size,
                    kept: URL(filePath: kept.path),
                    removable: removable.map { URL(filePath: $0.path) }
                )
            }
        }
        .sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    private struct AssetKey: Hashable {
        var fileName: String
        var size: Int64
    }

    private func unusedLocalAssets() -> [CleanupCandidate] {
        guard !playsets.playsets.isEmpty else { return [] }
        // Both sides as the game names them, as the playsets' missing-entry check matches.
        let tokens = PathTokens(roots.seenByGame)
        let used = Set(playsets.playsets.flatMap(\.assets).map { GamePathComparison.key(tokens.localPath($0.relativePath)) })
        return library.packages.filter { $0.source == .localAssets }.flatMap(\.assets)
            .filter { !used.contains(GamePathComparison.key($0.gamePath)) }
            .map { CleanupCandidate(url: URL(filePath: $0.path), size: $0.size) }
    }

    /// Skyve's cache files and its thumbnails folder, in the order its reset buttons clear them.
    /// The files the Compatibility area imports are named by ``WineSkyveFolder/CompatibilityFile``.
    static let wineSkyveCaches = [
        "ModDllCache.json",
        WineSkyveFolder.CompatibilityFile.catalogue.rawValue,
        WineSkyveFolder.CompatibilityFile.steamDLCs.rawValue,
        "SteamUsersCache.json",
        "Thumbs",
    ]

    private func caches() -> [CacheFile] {
        var files = [CacheFile(owner: .companionMod, url: roots.skyveFolder.appending(path: AssetInfoCache.fileName))]
        if let storage = roots.appStorage {
            files.append(CacheFile(owner: .app, url: storage.appending(path: SteamDetailsStore.relativePath)))
        }
        for folder in roots.crossOverBottles.map({ WineSkyveFolder.all(in: $0) }) ?? [] {
            files += Self.wineSkyveCaches.map { CacheFile(owner: .wineSkyve, url: folder.url.appending(path: $0)) }
        }
        return files.compactMap { file in
            guard let size = Self.size(of: file.url) else { return nil }
            var file = file
            file.size = size
            return file
        }
    }

    /// A file's size, or the total of a folder's files; `nil` when there is nothing there.
    private static func size(of url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isRegularFile == true { return Int64(values.fileSize ?? 0) }
        guard values.isDirectory == true else { return nil }
        var total: Int64 = 0
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: keys))?.fileSize ?? 0)
        }
        return total
    }
}

private extension Package {
    var steamWorkshopID: WorkshopID? {
        if case .workshop(let id) = id { id } else { nil }
    }
}

private extension CacheFile {
    init(owner: CacheOwner, url: URL) {
        self.init(owner: owner, url: url, size: 0)
    }
}
