import Foundation

/// This app's imported **Compatibility snapshot**.
public struct CompatibilitySnapshot: Sendable, Equatable, Codable {
    /// When it was imported. It ages from then on: the report shows this date.
    public var importedAt: Date
    /// The CrossOver bottle and bottle user it was imported from.
    public var bottle: String
    public var user: String
    /// When Wine Skyve last wrote the catalogue it was imported from.
    public var catalogueDate: Date?
    /// How many packages the catalogue reviews.
    public var packageCount: Int
}

/// Whether a **Compatibility snapshot** has been imported.
public enum CompatibilitySnapshotState: Sendable, Equatable {
    case notImported
    case imported(CompatibilitySnapshot)
    /// The stored snapshot could not be read; importing again replaces it.
    case unreadable(String)

    public var snapshot: CompatibilitySnapshot? {
        if case .imported(let snapshot) = self { snapshot } else { nil }
    }
}

/// A Wine Skyve compatibility catalogue that can be imported, in one bottle user's folder.
public struct WineSkyveCatalogue: Sendable, Equatable {
    public var bottle: String
    public var user: String
    /// When Wine Skyve last wrote it.
    public var modified: Date?
}

public enum CompatibilityImportError: Error, Equatable, CustomStringConvertible {
    /// No bottle holds a Wine Skyve compatibility catalogue.
    case noWineSkyveCatalogue
    /// The newest catalogue could not be read, so nothing was imported.
    case unreadableCatalogue(String)
    /// The app has no storage folder to import into.
    case noAppStorage
    case writeFailed(String)

    public var description: String {
        switch self {
        case .noWineSkyveCatalogue: "No CrossOver bottle holds Wine Skyve's compatibility catalogue."
        case .unreadableCatalogue(let message): "Wine Skyve's compatibility catalogue couldn't be read: \(message)"
        case .noAppStorage: "The app has no storage folder."
        case .writeFailed(let message): "The snapshot couldn't be saved: \(message)"
        }
    }
}

/// Which selection a **Compatibility report** checks.
public enum CompatibilityScope: String, Sendable, Hashable, CaseIterable {
    /// What the game loads now: the **Included** and **Enabled** state of the installed
    /// **Packages** in the **Game-side files**.
    case installed
    /// The **Current playset**'s selection of the installed **Packages**.
    case currentPlayset
}

/// How severe a report item is, from Skyve's notification levels. Ordered from least severe.
public enum CompatibilitySeverity: Int, Sendable, Hashable, Comparable, CaseIterable, CustomStringConvertible {
    case info
    case caution
    case missingDependency
    case warning
    case critical

    /// The band a Skyve notification level falls in; `nil` for 0, which reports nothing.
    init?(notification: Int) {
        switch notification {
        case ..<1: return nil
        case ..<30: self = .info
        case ..<40: self = .caution
        case ..<50: self = .missingDependency
        case ..<80: self = .warning
        default: self = .critical
        }
    }

    public var description: String {
        switch self {
        case .info: "Info"
        case .caution: "Caution"
        case .missingDependency: "Missing dependency"
        case .warning: "Warning"
        case .critical: "Action required"
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What kind of problem a report item is, after Skyve's report categories.
public enum CompatibilityCategory: String, Sendable, Hashable, CaseIterable {
    case stability = "Stability"
    case successors = "Successors"
    case requiredPackages = "Required items"
    case requiredItem = "Required by others"
    case missingDLC = "Missing DLC"
    case compatibility = "Compatibility"
    case alternatives = "Alternatives"
    case status = "Status"
    case ambiguous = "Ambiguous"
    case blacklisted = "Blacklisted"
    case info = "Info"
}

/// Where a report item comes from.
public enum CompatibilitySource: String, Sendable, Hashable {
    /// The imported **Compatibility snapshot**.
    case snapshot
    /// This app's own rules over public Steam data, for items no snapshot covers.
    case steam
}

/// A Workshop item a report item names.
public struct RelatedItem: Sendable, Hashable {
    public var id: WorkshopID
    /// Its name from the snapshot or Steam's data, `nil` when neither knows it.
    public var name: String?
    public var isInstalled: Bool
    /// The installed package it is, which the app shows when it's clicked; `nil` when it isn't
    /// installed, or where only ``isInstalled`` is known.
    public var package: Package.ID?

    public var displayName: String { name ?? "Workshop item \(id)" }
}

/// A DLC a report item names.
public struct RequiredDLC: Sendable, Hashable {
    public var id: UInt32
    public var name: String?

    public var displayName: String { name ?? "DLC \(id)" }
}

/// What a report item suggests doing.
public enum CompatibilityAction: Sendable, Hashable {
    /// Leave the package out of the **Current playset**.
    case exclude
    /// Queue the package to unsubscribe at the next game start.
    case unsubscribe
    /// Leave the package out of the **Current playset** and use its successor instead, as Skyve
    /// does: the first successor named is included, or subscribed to when it isn't installed.
    case switchTo([WorkshopID])
    /// Include items that aren't in use, subscribing to those that aren't installed.
    case include([WorkshopID])
    /// Include this package, which others need.
    case includeThis
    /// Queue the other packages named to unsubscribe at the next game start.
    case unsubscribeOthers([WorkshopID])
    /// Leave the other packages named out of the **Current playset**.
    case excludeOthers([WorkshopID])
    /// Keep only one of the packages named.
    case selectOne
    case configure

    public var title: String {
        switch self {
        case .exclude: "Exclude"
        case .unsubscribe: "Unsubscribe"
        case .switchTo: "Use the successor"
        case .include, .includeThis: "Include"
        case .unsubscribeOthers: "Unsubscribe from the others"
        case .excludeOthers: "Exclude the others"
        case .selectOne: "Keep only one"
        case .configure: "Check its settings"
        }
    }
}

/// One change a report action would make, described before anything is written.
public struct PlannedChange: Sendable, Hashable {
    /// The file it changes, such as `Profiles/Yo.json` or `SubscriptionTransfer.xml`.
    public var file: String
    public var change: String
}

/// What a report action would write: edits to the **Current playset**, which is then applied,
/// and changes to the **Subscription queue**.
public struct CompatibilityActionPreview: Sendable, Hashable {
    public var action: CompatibilityAction
    /// Why the action would be refused now, or `nil` when it would be written.
    public var refusal: ReadOnlyReason?
    /// Whether the action only changes the **Subscription queue**, and the queue already holds
    /// that change: it has been done, and waits for the next game start.
    public var isQueued: Bool
    /// What ``Core/performCompatibilityActions(_:scope:)`` writes for it.
    var plan: CompatibilityActionPlan

    public var changes: [PlannedChange] { plan.changes }
}

/// One problem in a **Compatibility report**.
public struct CompatibilityItem: Sendable, Hashable, Identifiable {
    public var id: String
    public var package: Package.ID
    public var packageName: String
    public var category: CompatibilityCategory
    public var severity: CompatibilitySeverity
    public var source: CompatibilitySource
    /// What is wrong, in a sentence.
    public var message: String
    /// The catalogue's note, when it has one.
    public var note: String?
    public var related: [RelatedItem]
    public var dlcs: [RequiredDLC]
    public var action: CompatibilityAction?
    /// Whether the player snoozed it. A snoozed item stays in the report, and doesn't count
    /// toward its package's severity or Apply All.
    public var isSnoozed: Bool
    /// Its entry in Skyve's snoozes, `nil` for a local package, which Skyve can't snooze.
    var snooze: CompatibilitySnooze?
    /// Whether Apply All may run its action. An Unsubscribe that rests on a short Workshop
    /// description from Wine Skyve's ageing cache is left to the player.
    var isInApplyAll = true
    /// What ``action`` would write, for actions that write. `nil` for an action that writes
    /// nothing, or that needs a **Current playset** when there is none.
    public var preview: CompatibilityActionPreview?
}

/// The **Compatibility report** for one ``CompatibilityScope``.
public struct CompatibilityReport: Sendable, Equatable {
    public var scope: CompatibilityScope
    /// The **Current playset** checked, for that scope.
    public var playsetName: String?
    /// The snapshot the report used, `nil` when none is imported: the report then comes from
    /// the Steam rules alone.
    public var snapshot: CompatibilitySnapshot?
    /// When Steam's item details were last fetched, `nil` when never.
    public var steamDetailsDate: Date?
    /// Most severe first, then by package name.
    public var items: [CompatibilityItem]

    /// The items the report lists, as Skyve's does: those of a package with something above
    /// Info that isn't snoozed, and every snoozed item, so it can be unsnoozed. A package's
    /// items stay readable in its inspector either way.
    public var listedItems: [CompatibilityItem] {
        items.filter { $0.isSnoozed || (severities[$0.package] ?? .info) > .info }
    }

    public func items(for package: Package.ID) -> [CompatibilityItem] {
        items.filter { $0.package == package }
    }

    /// The most severe item about `package` that isn't snoozed, for its badge.
    public func severity(for package: Package.ID) -> CompatibilitySeverity? {
        severities[package]
    }

    var severities: [Package.ID: CompatibilitySeverity] = [:]

    init(scope: CompatibilityScope, playsetName: String?, snapshot: CompatibilitySnapshot?, steamDetailsDate: Date?, items: [CompatibilityItem]) {
        self.scope = scope
        self.playsetName = playsetName
        self.snapshot = snapshot
        self.steamDetailsDate = steamDetailsDate
        self.items = items.sorted { ($1.severity, $0.packageName.localizedLowercase, $0.id) < ($0.severity, $1.packageName.localizedLowercase, $1.id) }
        severities = self.items.filter { !$0.isSnoozed }.reduce(into: [:]) { worst, item in
            worst[item.package] = max(worst[item.package] ?? item.severity, item.severity)
        }
    }
}

extension Core {
    /// The imported **Compatibility snapshot**, if any. Reading it needs no bottle.
    public func compatibilitySnapshot() -> CompatibilitySnapshotState {
        CompatibilityStore(storage: roots.appStorage).snapshotState()
    }

    /// Every Wine Skyve compatibility catalogue in the CrossOver bottles, newest first.
    public func wineSkyveCatalogues() -> [WineSkyveCatalogue] {
        CompatibilityStore.catalogueFolders(in: roots.crossOverBottles).map { folder, modified in
            WineSkyveCatalogue(bottle: folder.bottle, user: folder.user, modified: modified)
        }
    }

    /// Imports the newest Wine Skyve compatibility catalogue into the app's storage, replacing
    /// any earlier snapshot. The bottle is only read. Re-importing is the player's choice.
    @discardableResult
    public func importCompatibilitySnapshot(now: Date = .now) throws(CompatibilityImportError) -> CompatibilitySnapshot {
        try CompatibilityStore(storage: roots.appStorage).importSnapshot(from: roots.crossOverBottles, now: now, gate: writeGate)
    }

    /// Fetches Steam's public details of the library's Workshop items and keeps them in the
    /// app's storage for the Steam rules. Only when the player asks. Returns the fetch date.
    @discardableResult
    public func refreshSteamDetails(for library: Library, using client: some SteamHTTPClient, now: Date = .now) async throws -> Date {
        let ids = library.packages.compactMap(\.id.workshopID)
        let files = try await SteamWebAPI.publishedFiles(ids, client: client)
        try SteamDetailsStore(storage: roots.appStorage).save(files, fetchedAt: now, gate: writeGate)
        return now
    }

    /// The **Compatibility report** for the installed **Packages**, checked against `scope`.
    /// With `treatingOptionalAsRequired`, items a package only works better with are reported
    /// like the items it needs, as with Skyve's TreatOptionalAsRequired setting.
    public func compatibilityReport(scope: CompatibilityScope, treatingOptionalAsRequired: Bool = false) async -> CompatibilityReport {
        await compatibilityReport(scope: scope, library: library(), playsets: playsets(), treatingOptionalAsRequired: treatingOptionalAsRequired)
    }

    /// The **Compatibility report** for a library and playsets already read, so a caller that
    /// keeps them current doesn't scan again.
    public func compatibilityReport(scope: CompatibilityScope, library: Library, playsets: Playsets, treatingOptionalAsRequired: Bool = false) async -> CompatibilityReport {
        let store = CompatibilityStore(storage: roots.appStorage)
        let gameSide = GameSideFiles(gameData: roots.gameData)
        let refusal = writeGate.readOnlyReason(while: await processProbe.runningProcesses())
        let snapshot = store.snapshotState().snapshot
        let steamDetails = SteamDetailsStore(storage: roots.appStorage).read()
        let context = CompatibilityContext(
            scope: scope,
            library: library,
            playset: scope == .currentPlayset ? playsets.current : nil,
            currentPlaysetName: playsets.current?.name,
            gameSide: gameSide,
            data: store.snapshotData(),
            steamDetails: steamDetails,
            queue: subscriptionQueue(),
            snoozes: Set(CompatibilitySnoozeStore(storage: roots.appStorage).read()),
            refusal: refusal,
            treatsOptionalAsRequired: treatingOptionalAsRequired
        )
        return CompatibilityReport(
            scope: scope,
            playsetName: context.playset?.name,
            snapshot: snapshot,
            steamDetailsDate: steamDetails?.fetchedAt,
            items: context.items()
        )
    }
}
