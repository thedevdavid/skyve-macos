import Foundation
import SkyveCore

/// A row in the Mods or Assets table: the app's own view of a **Package**'s content, so
/// **Included** and **Enabled** columns can be added beside the scanned fields.
nonisolated protocol LibraryRow: Identifiable, Equatable, Sendable {
    var packageID: Package.ID { get }
    var name: String { get }
    var source: PackageSource { get }
    var isRequired: Bool { get }
    var subscription: SubscriptionState? { get }
    var workshopID: WorkshopID? { get }
    /// **Included** in the **Current playset**; a **Required mod** always is.
    var isIncluded: Bool { get }
    /// The **Enabled** flag the **Current playset** stores, or `nil` for an **Asset**.
    var enabledFlag: Bool? { get }
    /// The text search matches against: names, folder (a Workshop package's is its **Workshop
    /// id**) and files.
    var searchKey: String { get }
    /// Whether the row is an **Asset** in a package with a **Mod**, which the Link Mod Assets
    /// setting ties to the mod and hides from the Assets page.
    var isModPackageAsset: Bool { get }
    /// The edits that include or exclude this row in the **Current playset**: with
    /// `linkingModAssets`, a mod's edit carries its package's assets along. None for excluding
    /// a **Required mod**, which stays included with its assets.
    func includedEdits(_ isOn: Bool, keepingEnabledApart: Bool, linkingModAssets: Bool) -> [PlaysetEdit]
    /// The edit that switches an included mod on or off, or `nil` for a row that isn't an
    /// included mod, or for switching off a **Required mod**.
    func enabledEdit(_ isOn: Bool) -> PlaysetEdit?
    /// What Move to Trash moves for this row, as Skyve's Delete does.
    var trashTarget: TrashTarget { get }
    /// What Show in Finder selects for this row, or `nil` for its package's folder.
    var location: URL? { get }
    /// When Steam last updated the Workshop item, the newest time it knows; `nil` for a local row.
    var updated: Date? { get }
    /// When the row's files were last written, as Skyve dates a download ("Date Subscribed").
    var localTime: Date? { get }
    /// Who published the Workshop item, when the **Compatibility snapshot** knows.
    var author: WorkshopAuthor? { get set }
    /// The worst thing the **Compatibility report** says about the row's package.
    var severity: CompatibilitySeverity? { get set }
    /// Whether this playset includes the row.
    func isIncluded(in playset: PlaysetMembership) -> Bool
    /// Whether the rows have an **Enabled** flag, as **Mods** do.
    static var hasEnabledFlag: Bool { get }
}

extension Sequence where Element: LibraryRow {
    /// The rows' **Workshop ids**, each once, in the rows' order.
    nonisolated var workshopIDs: [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return compactMap(\.workshopID).filter { seen.insert($0).inserted }
    }
}

nonisolated extension LibraryRow {
    /// What the search box matches: the ``searchKey`` and the author's name, as in Skyve.
    var searchableText: String {
        author?.name.map { "\(searchKey)\n\($0)" } ?? searchKey
    }

    /// The row with the author and severity known now, which the scan doesn't give.
    func annotated(_ annotations: RowAnnotations) -> Self {
        var row = self
        row.author = workshopID.flatMap { annotations.authors[$0] }
        row.severity = annotations.report?.severity(for: packageID)
        return row
    }
}

/// What the rows learn after the scan: the authors from the **Compatibility snapshot** and the
/// severities from the **Compatibility report**.
nonisolated struct RowAnnotations: Equatable {
    var authors: [WorkshopID: WorkshopAuthor] = [:]
    var report: CompatibilityReport?
}

/// One **Mod**: a package with a code plugin.
nonisolated struct ModRow: LibraryRow, Equatable {
    var id: Package.ID { packageID }
    let packageID: Package.ID
    let name: String
    let source: PackageSource
    let isRequired: Bool
    let subscription: SubscriptionState?
    let versionText: String
    /// The version packed into one number for sorting; 0 when unknown.
    let versionSortKey: UInt64
    let isIncluded: Bool
    /// The **Enabled** flag the **Current playset** stores for the mod.
    let isEnabled: Bool
    let workshopID: WorkshopID?
    let folder: String
    /// The game paths of the package's **Assets**, which Link Mod Assets includes and
    /// excludes with the mod.
    let assetGamePaths: [String]
    let size: Int64
    let updated: Date?
    let localTime: Date?
    var author: WorkshopAuthor?
    var severity: CompatibilitySeverity?
    let searchKey: String

    init?(_ package: Package, in membership: PlaysetMembership) {
        guard let mod = package.mod else { return nil }
        packageID = package.id
        name = mod.name
        source = package.source
        isRequired = package.isRequired
        subscription = package.workshopItem?.subscription
        versionText = mod.version?.description ?? ""
        versionSortKey = mod.version.map {
            UInt64($0.major) << 48 | UInt64($0.minor) << 32 | UInt64($0.build) << 16 | UInt64($0.revision)
        } ?? 0
        isIncluded = package.isRequired || membership.includesMod(of: package)
        isEnabled = package.isRequired || membership.enablesMod(of: package)
        workshopID = package.workshopID
        folder = package.relativePath
        assetGamePaths = package.assets.map(\.gamePath)
        size = package.size
        updated = package.workshopItem.flatMap { $0.latestTimeUpdated ?? $0.timeUpdated }
        localTime = package.localTime
        searchKey = [mod.name, package.relativePath, mod.mainDLL].joined(separator: "\n")
    }
}

/// One **Asset**: a `.crp` file in a package.
nonisolated struct AssetRow: LibraryRow, Equatable {
    /// The asset's file path, unique across the library.
    let id: String
    let packageID: Package.ID
    let name: String
    let fileName: String
    let packageName: String
    let source: PackageSource
    let isRequired: Bool
    let subscription: SubscriptionState?
    /// The asset's path as the game builds it, which a playset edit names it by.
    let gamePath: String
    let isIncluded: Bool
    let isModPackageAsset: Bool
    let workshopID: WorkshopID?
    let size: Int64
    let updated: Date?
    let localTime: Date?
    var author: WorkshopAuthor?
    var severity: CompatibilitySeverity?
    let searchKey: String

    static func rows(for package: Package, in membership: PlaysetMembership) -> [AssetRow] {
        package.assets.map { AssetRow(asset: $0, in: package, membership: membership) }
    }

    private init(asset: Asset, in package: Package, membership: PlaysetMembership) {
        id = asset.path
        gamePath = asset.gamePath
        isIncluded = membership.includes(asset)
        isModPackageAsset = package.mod != nil
        packageID = package.id
        name = asset.name
        fileName = asset.fileName
        packageName = package.displayName
        source = package.source
        isRequired = package.isRequired
        subscription = package.workshopItem?.subscription
        workshopID = package.workshopID
        size = asset.size
        updated = package.workshopItem.flatMap { $0.latestTimeUpdated ?? $0.timeUpdated }
        localTime = asset.localTime
        searchKey = [asset.name, asset.fileName, package.relativePath].joined(separator: "\n")
    }
}

nonisolated extension ModRow {
    func includedEdits(_ isOn: Bool, keepingEnabledApart: Bool, linkingModAssets: Bool) -> [PlaysetEdit] {
        Self.includedEdits(
            of: packageID, isRequired: isRequired, assetGamePaths: linkingModAssets ? assetGamePaths : [],
            isOn, keepingEnabledApart: keepingEnabledApart
        )
    }

    /// As the playset contents tab does: kept apart, including adds the mod with the flag the
    /// game has; otherwise it also enables it. The assets at `assetGamePaths` follow the mod.
    static func includedEdits(of id: Package.ID, isRequired: Bool, assetGamePaths: [String], _ isOn: Bool, keepingEnabledApart: Bool) -> [PlaysetEdit] {
        if !isOn, isRequired { return [] }
        let mod: PlaysetEdit = isOn && !keepingEnabledApart ? .setModEnabled(id, true) : .setModIncluded(id, isOn)
        return [mod] + assetGamePaths.map { .setAssetIncluded(gamePath: $0, isOn) }
    }

    /// Never for an excluded mod: the core would include it.
    func enabledEdit(_ isOn: Bool) -> PlaysetEdit? {
        guard isIncluded, isOn || !isRequired else { return nil }
        return .setModEnabled(packageID, isOn)
    }

    var isModPackageAsset: Bool { false }
    var enabledFlag: Bool? { isEnabled }
    static var hasEnabledFlag: Bool { true }
    var enabledSortKey: Int { isEnabled ? 0 : 1 }
    var trashTarget: TrashTarget { .package(packageID) }
    var location: URL? { nil }
    func isIncluded(in playset: PlaysetMembership) -> Bool { playset.hasModEntry(for: packageID) }
}

nonisolated extension AssetRow {
    func includedEdits(_ isOn: Bool, keepingEnabledApart: Bool, linkingModAssets: Bool) -> [PlaysetEdit] {
        [.setAssetIncluded(gamePath: gamePath, isOn)]
    }

    func enabledEdit(_ isOn: Bool) -> PlaysetEdit? { nil }
    var enabledFlag: Bool? { nil }
    static var hasEnabledFlag: Bool { false }

    /// A local asset is moved by itself; a Workshop asset takes its whole package with it.
    var trashTarget: TrashTarget { isLocal ? .localAsset(path: id) : .package(packageID) }
    var location: URL? { isLocal ? URL(filePath: id) : nil }
    private var isLocal: Bool { source == .localAssets || source == .localMods }
    func isIncluded(in playset: PlaysetMembership) -> Bool { playset.hasAssetEntry(atGamePath: gamePath) }
}

nonisolated extension LibraryRow {
    var sourceName: String { source.name }
    var includedSortKey: Int { isIncluded ? 0 : 1 }
    var subscriptionName: String { subscription?.name ?? "" }
    /// The Author column: the author's name, else their Steam user id; empty for a local row.
    var authorText: String { author.map { $0.name ?? String($0.userID) } ?? "" }
    /// Rows Steam has no time for sort as the oldest.
    var updatedSortKey: Date { updated ?? .distantPast }
    var localTimeSortKey: Date { localTime ?? .distantPast }
}

nonisolated extension Package {
    var workshopID: WorkshopID? {
        if case .workshop(let id) = id { id } else { nil }
    }

    /// The name the app shows for the package: its mod's name, else its only asset's name,
    /// else its folder.
    var displayName: String {
        mod?.name ?? (assets.count == 1 ? assets[0].name : relativePath)
    }
}

nonisolated extension PackageSource {
    var name: String {
        switch self {
        case .workshop: "Workshop"
        case .localMods: "Local mod"
        case .gameMods: "Game"
        case .localAssets: "Local asset"
        }
    }
}

nonisolated extension EnabledFlag {
    /// A mod with no key reads as disabled in the game, which writes a key only when the flag
    /// is set (ADR 0003).
    var name: String {
        switch self {
        case .enabled: "Enabled"
        case .disabled: "Disabled"
        case .noFlag: "Disabled, no key yet"
        }
    }
}

nonisolated extension SubscriptionState {
    var name: String {
        switch self {
        case .subscribed: "Subscribed"
        case .notSubscribed: "Not subscribed"
        case .unknown: "Unknown"
        }
    }
}

/// The Workshop page of an item, in Steam or, with the Open Links in Browser setting on, in the
/// web browser. The only `steam://` URL the app opens, and only when the player asks.
func workshopPageURL(_ id: WorkshopID) -> URL {
    OpenLinksInBrowserSetting.isOn ? workshopWebLink(id) : URL(string: "steam://url/CommunityFilePage/\(id)")!
}
