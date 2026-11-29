import Foundation

/// The game's DLCs, as far as the local files tell.
public struct DLCList: Sendable, Equatable {
    /// Every DLC that `DlcConfig.xml`, a **Playset**, Steam's app manifest or the store's page
    /// of the game names, sorted by name, unnamed ones last.
    public var dlcs: [DLC]
    /// When the store data was last fetched, or `nil` when it never was.
    public var storeFetchedAt: Date?

    public func dlc(_ id: UInt32) -> DLC? {
        dlcs.first { $0.id == id }
    }
}

/// One DLC of the game.
public struct DLC: Sendable, Equatable, Identifiable {
    /// Its Steam app id.
    public var id: UInt32
    /// Its name from Steam's app cache, else from Wine Skyve's DLC cache, else from the store
    /// data, such as `Cities: Skylines - After Dark`. `nil` when none has it.
    public var name: String?
    public var ownership: DLCOwnership
    /// Steam has downloaded content for it, such as a radio station's music. Most DLCs only
    /// unlock content in the game itself, so this is often false for owned DLCs.
    public var isDownloaded: Bool
    /// `DlcConfig.xml` removes it, so the **Companion mod** keeps the game from loading it.
    public var isExcluded: Bool
    /// The **Playsets** that exclude it, by name.
    public var excludingPlaysets: [String]
    /// What the Steam store said about it at the last fetch, or `nil` before one.
    public var store: DLCStoreDetails?

    /// Its page on the Steam store.
    public var storePage: URL { DLCStoreDetails.storePage(of: id) }

    /// The name without the game's `Cities: Skylines - ` prefix, else `DLC <app id>`.
    public var displayName: String {
        guard let name else { return "DLC \(id)" }
        let prefix = "Cities: Skylines - "
        return name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }
}

/// Whether the player owns a DLC.
public enum DLCOwnership: Sendable, Hashable {
    /// The **Companion mod** found it owned at the last game start.
    case owned
    /// The Companion mod checked at the last game start and found it not owned.
    case notOwned
    /// `DlcConfig.xml` has no owned list yet, because the game hasn't started with the
    /// Companion mod since Skyve wrote it.
    case unknown
}

extension Core {
    /// The DLC list from `DlcConfig.xml`, the **Playsets**, Steam's app manifest and app cache,
    /// Wine Skyve's DLC cache and the store data last fetched. Nothing is written or fetched.
    public func dlcs() async -> DLCList {
        let config = (try? Data(contentsOf: roots.gameData.appending(path: GameSideFile.dlcConfig.relativePath)))
            .flatMap { try? DlcConfig(document: $0) } ?? DlcConfig()
        let playsets = await playsets().playsets
        let downloaded = DLCSources.downloadedDLCs(roots: roots)
        let store = DLCStoreRecordFile(storage: roots.appStorage).read()
        let ids = DLCSources.uniqueIDs(
            config.availableDLCs + config.ownedDLCs + config.removedDLCs + playsets.flatMap(\.excludedDLCs) + downloaded.sorted()
                + (store?.gameDLCs ?? [])
        )
        var names = DLCSources.names(of: Set(ids), roots: roots)
        for details in store?.details ?? [] where names[details.id] == nil {
            names[details.id] = details.name
        }
        let owned = Set(config.ownedDLCs)
        let removed = Set(config.removedDLCs)

        let dlcs = ids.map { id in
            DLC(
                id: id,
                name: names[id],
                ownership: config.ownedDLCs.isEmpty ? .unknown : owned.contains(id) ? .owned : .notOwned,
                isDownloaded: downloaded.contains(id),
                isExcluded: removed.contains(id),
                excludingPlaysets: playsets.filter { $0.excludedDLCs.contains(id) }.map(\.name),
                store: store?.details(of: id)
            )
        }
        return DLCList(dlcs: dlcs.sorted(by: DLCSources.isListedBefore), storeFetchedAt: store?.fetchedAt)
    }

    /// Fetches the Steam store's page of each DLC in `ids`, saves what it says in the app's
    /// storage, and returns the list with it. With `ids` `nil`, it first fetches the game's own
    /// page for the store's list of its DLCs, then every DLC the list knows.
    ///
    /// The only network requests the DLC area makes, to the store's keyless `appdetails`, one
    /// app per request as Skyve asks. The app calls it when the player opens a DLC whose data
    /// it hasn't fetched, and when the player asks, never on a timer. A DLC whose request fails
    /// keeps what was saved; when every request fails, it throws and saves nothing.
    public func refreshDLCStoreDetails(_ ids: [UInt32]? = nil, using client: some SteamHTTPClient, now: Date = .now) async throws -> DLCList {
        var gameDLCs: [UInt32]?
        var wanted = ids ?? []
        var failure: (any Error)?
        if ids == nil {
            let game = UInt32(SteamLibraries.gameAppID)!
            do {
                gameDLCs = try SteamStoreAPI.app(game, in: await client.get(SteamStoreAPI.appDetails, query: SteamStoreAPI.query(game)))?.dlcs
            } catch {
                failure = error
            }
            wanted = DLCSources.uniqueIDs((gameDLCs ?? []) + (await dlcs()).dlcs.map(\.id))
        }
        var fetched: [DLCStoreDetails] = []
        for id in wanted {
            try Task.checkCancellation()
            do {
                if let app = try SteamStoreAPI.app(id, in: await client.get(SteamStoreAPI.appDetails, query: SteamStoreAPI.query(id))) {
                    fetched.append(app.details)
                }
            } catch {
                failure = error
            }
        }
        if let failure, fetched.isEmpty, gameDLCs == nil { throw failure }
        try DLCStoreRecordFile(storage: roots.appStorage).save(fetched, gameDLCs: gameDLCs, fetchedAt: now, gate: writeGate)
        return await dlcs()
    }
}

/// Where the DLC list's facts come from, besides `DlcConfig.xml` and the playsets.
enum DLCSources {
    static func uniqueIDs(_ ids: [UInt32]) -> [UInt32] {
        var seen: Set<UInt32> = []
        return ids.filter { seen.insert($0).inserted }
    }

    /// Names from Steam's `appcache/appinfo.vdf`, then from Wine Skyve's `SteamDlcsCache.json`
    /// in the bottles, newest first, then from the copy in the **Compatibility snapshot**.
    static func names(of ids: Set<UInt32>, roots: Roots) -> [UInt32: String] {
        var names = (try? Data(contentsOf: roots.steam.appending(path: "appcache/appinfo.vdf")))
            .flatMap { try? SteamAppInfo(data: $0, apps: ids).names } ?? [:]
        let caches = roots.crossOverBottles.map { WineSkyveFolder.all(in: $0) }?.map { $0.file(.steamDLCs) } ?? []
        let wineSkyve = caches
            .compactMap { file in (try? Data(contentsOf: file)).map { (file, $0) } }
            .sorted { modified($0.0) > modified($1.0) }
            .compactMap { try? WineSkyveSteamDLCs(json: $0.1).names }
        let snapshot = CompatibilityStore(storage: roots.appStorage).snapshotData()?.dlcNames
        for source in wineSkyve + [snapshot].compactMap(\.self) {
            names.merge(source.filter { ids.contains($0.key) }) { steam, _ in steam }
        }
        return names
    }

    private static func modified(_ file: URL) -> Date {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// The DLC app ids in the game's `appmanifest_255710.acf` that have an installed depot.
    static func downloadedDLCs(roots: Roots) -> Set<UInt32> {
        let steamapps = roots.gameInstall.deletingLastPathComponent().deletingLastPathComponent()
        guard let data = try? Data(contentsOf: steamapps.appending(path: "appmanifest_\(SteamLibraries.gameAppID).acf")) else { return [] }
        let manifest = KeyValues(parsing: String(decoding: data, as: UTF8.self))
        let depots = (manifest["AppState"] ?? manifest)["InstalledDepots"]?.entries ?? []
        return Set(depots.compactMap { $0.value["dlcappid"]?.value.flatMap { UInt32($0) } })
    }

    static func isListedBefore(_ lhs: DLC, _ rhs: DLC) -> Bool {
        switch (lhs.name, rhs.name) {
        case let (left?, right?) where left != right: left.localizedStandardCompare(right) == .orderedAscending
        case (_?, nil): true
        case (nil, _?): false
        default: lhs.id < rhs.id
        }
    }
}
