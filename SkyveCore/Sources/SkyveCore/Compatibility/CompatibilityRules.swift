import Foundation

/// Builds a **Compatibility report**: the snapshot's rules for the packages it reviews, and this
/// app's own rules over public Steam data for the Workshop packages it doesn't.
///
/// The categories, severities and the order in which rules apply follow Skyve's report, read
/// for behaviour only. Where the cached catalogue gives a severity with a rule, that one is used.
struct CompatibilityContext {
    let scope: CompatibilityScope
    let library: Library
    let playset: Playset?
    let gameSide: GameSideFiles
    let data: SnapshotData?
    let steamDetails: SteamDetails?
    /// The **Current playset**, which every report action edits, whatever the scope.
    let currentPlaysetName: String?
    /// When the report is built, for Skyve's check of how long ago a mod was updated.
    let now: Date
    /// The **Subscription queue**, so an action it already holds reads as done.
    let queue: SubscriptionQueue?
    /// The player's snoozes.
    let snoozes: Set<CompatibilitySnooze>
    let refusal: ReadOnlyReason?
    /// Whether optional items are reported like required ones, as with Skyve's
    /// TreatOptionalAsRequired setting.
    let treatsOptionalAsRequired: Bool

    private let installed: [WorkshopID: Package]
    private let inUse: Set<Package.ID>
    private let entries: [WorkshopID: CompatibilityCatalogue.Entry]
    private let authors: [UInt64: CompatibilityCatalogue.Author]
    private let steamFiles: [WorkshopID: SteamPublishedFile]
    private let blacklistedIDs: Set<UInt64>
    private let blacklistedNames: Set<String>
    /// The catalogue's entries by their mod's file name, ignoring case, for local copies.
    private let entriesByFileName: [String: CompatibilityCatalogue.Entry]
    /// What each item needs and what stands in for it, shared with the **Load order**.
    let requirements: ModRequirements

    init(
        scope: CompatibilityScope,
        library: Library,
        playset: Playset?,
        currentPlaysetName: String? = nil,
        now: Date = .now,
        gameSide: GameSideFiles,
        data: SnapshotData?,
        steamDetails: SteamDetails?,
        queue: SubscriptionQueue? = nil,
        snoozes: Set<CompatibilitySnooze> = [],
        refusal: ReadOnlyReason?,
        treatsOptionalAsRequired: Bool = false
    ) {
        self.scope = scope
        self.library = library
        self.playset = playset
        self.gameSide = gameSide
        self.data = data
        self.steamDetails = steamDetails
        self.currentPlaysetName = currentPlaysetName
        self.now = now
        self.queue = queue
        self.snoozes = snoozes
        self.treatsOptionalAsRequired = treatsOptionalAsRequired
        self.refusal = refusal
        installed = Dictionary(library.packages.compactMap { package in package.id.workshopID.map { ($0, package) } }) { first, _ in first }
        let selection = playset.map(PlaysetSelection.init)
        inUse = Set(library.packages.filter { Self.isInUse($0, scope: scope, selection: selection) }.map(\.id))
        let catalogue = data?.catalogue
        entries = Dictionary((catalogue?.packages ?? []).map { ($0.id, $0) }) { first, _ in first }
        authors = Dictionary((catalogue?.authors ?? []).map { ($0.id, $0) }) { first, _ in first }
        steamFiles = Dictionary((steamDetails?.files ?? []).map { ($0.id, $0) }) { first, _ in first }
        blacklistedIDs = Set(catalogue?.blacklistedIDs ?? [])
        blacklistedNames = Set((catalogue?.blacklistedNames ?? []).map { $0.lowercased() })
        entriesByFileName = Dictionary((catalogue?.packages ?? []).filter { !$0.fileName.isEmpty }.map { ($0.fileName.lowercased(), $0) }) { first, _ in first }
        requirements = ModRequirements(data: data)
    }

    func items() -> [CompatibilityItem] {
        var items: [CompatibilityItem] = []
        var requiredBy: [WorkshopID: [Package]] = [:]
        for package in library.packages {
            var builder = ItemBuilder(context: self, package: package)
            builder.addBlacklist()
            if let id = package.id.workshopID {
                if let entry = entries[id] {
                    builder.addSnapshotRules(entry, requiredBy: &requiredBy)
                } else {
                    builder.addSteamRules(id, requiredBy: &requiredBy)
                }
            } else if let mod = package.mod, let entry = entriesByFileName[(mod.mainDLL as NSString).lastPathComponent.lowercased()] {
                builder.addLocalCopy(of: entry)
            }
            items += builder.items
        }
        for (id, requirers) in requiredBy {
            guard let package = installed[id], !inUse.contains(package.id) else { continue }
            var builder = ItemBuilder(context: self, package: package)
            builder.addRequiredBy(requirers)
            items += builder.items
        }
        return items
    }

    // MARK: State

    /// Whether `package` loads in the scope: an included and enabled **Mod**, or for a package
    /// of **Assets** alone, any included asset. In the playset scope, whether the
    /// **Current playset** has it, enabled.
    private static func isInUse(_ package: Package, scope: CompatibilityScope, selection: PlaysetSelection?) -> Bool {
        switch scope {
        case .installed:
            if package.mod != nil {
                guard let state = package.modState else { return false }
                return state.isIncluded && state.enabled == .enabled
            }
            return package.assets.contains(where: \.isIncluded)
        case .currentPlayset:
            guard let selection else { return false }
            let id = package.id.workshopID?.rawValue
            let key = GamePathComparison.key(package.path)
            if package.mod != nil {
                return id.map(selection.enabledModIDs.contains) == true || selection.enabledModPaths.contains(key)
            }
            return id.map(selection.assetPackageIDs.contains) == true || selection.assetFolders.contains(key)
        }
    }

    /// What a **Playset** selects, keyed for lookup by Workshop id and by folder path.
    private struct PlaysetSelection {
        var enabledModIDs: Set<UInt64> = []
        var enabledModPaths: Set<String> = []
        var assetPackageIDs: Set<UInt64> = []
        /// Each local asset's path and every folder above it, so a package matches whichever
        /// folder holds the asset, or the file itself for a loose asset.
        var assetFolders: Set<String> = []

        init(_ playset: Playset) {
            for mod in playset.mods where mod.isEnabled {
                if let id = mod.workshopID { enabledModIDs.insert(id) }
                enabledModPaths.insert(GamePathComparison.key(mod.localPath))
            }
            for asset in playset.assets {
                if let id = asset.workshopID { assetPackageIDs.insert(id) }
                var key = Substring(GamePathComparison.key(asset.localPath))
                while !key.isEmpty, assetFolders.insert(String(key)).inserted, let slash = key.lastIndex(of: "/") {
                    key = key[..<slash]
                }
            }
        }
    }

    func isInUse(_ package: Package) -> Bool { inUse.contains(package.id) }

    func isInUse(_ id: WorkshopID) -> Bool { installed[id].map(isInUse) ?? false }

    func isInstalled(_ id: WorkshopID) -> Bool { installed[id] != nil }

    func installedPackage(_ id: WorkshopID) -> Package? { installed[id] }

    /// Whether a required item is met: it or one of its stand-ins is in use, as the
    /// **Load order** reads it (``ModRequirements/standIns(for:)``).
    func isSatisfied(_ id: WorkshopID) -> Bool {
        requirements.standIns(for: id).contains(where: isInUse)
    }

    func entry(_ id: WorkshopID) -> CompatibilityCatalogue.Entry? { entries[id] }

    func author(_ id: UInt64) -> CompatibilityCatalogue.Author? { authors[id] }

    func isBlacklisted(_ package: Package) -> Bool {
        if let id = package.id.workshopID, blacklistedIDs.contains(id.rawValue) { return true }
        let names = [package.relativePath, package.folder.lastPathComponent, package.mod?.name].compactMap { $0?.lowercased() }
        return names.contains(where: blacklistedNames.contains)
    }

    /// Skyve leaves out of a suggestion any item that is blacklisted, gone from Steam, broken
    /// or deprecated.
    func shouldNotBeUsed(_ id: WorkshopID) -> Bool {
        if blacklistedIDs.contains(id.rawValue) { return true }
        if steamFiles[id]?.exists == false || data?.steamMods?.items[id]?.isRemoved == true { return true }
        guard let entry = entries[id] else { return false }
        return entry.stability == Stability.broken || entry.statuses.contains { $0.type == StatusType.deprecated }
    }

    func name(of id: WorkshopID) -> String? {
        if let name = entries[id]?.name, !name.isEmpty { return name }
        if let title = steamFiles[id]?.title, !title.isEmpty { return title }
        if let name = data?.steamMods?.items[id]?.name, !name.isEmpty { return name }
        return installed[id]?.mod?.name
    }

    func related(_ ids: [WorkshopID]) -> [RelatedItem] {
        ids.map { RelatedItem(id: $0, name: name(of: $0), isInstalled: isInstalled($0), package: installedPackage($0)?.id) }
    }

    func steamFile(_ id: WorkshopID) -> SteamPublishedFile? { steamFiles[id] }

    /// Whether Steam's data marks the item incompatible.
    func isMarkedIncompatible(_ id: WorkshopID) -> Bool {
        data?.steamMods?.items[id]?.isIncompatible == true || steamFiles[id]?.tags.contains { $0.lowercased() == "incompatible" } == true
    }

    func steamMod(_ id: WorkshopID) -> WineSkyveSteamMods.Item? { data?.steamMods?.items[id] }

    /// The required DLCs that aren't available: not owned, or removed in the scope. Empty when
    /// `DlcConfig.xml` can't say which DLCs are owned. Like Skyve, ids up to 10 are left out:
    /// they aren't Steam app ids.
    func missingDLCs(_ ids: [UInt32]) -> [RequiredDLC] {
        guard let owned = gameSide.dlcConfig.map({ Set($0.ownedDLCs) }) else { return [] }
        let removed = Set(scope == .currentPlayset ? playset?.excludedDLCs ?? [] : gameSide.removedDLCs)
        return ids
            .filter { $0 > 10 && (!owned.contains($0) || removed.contains($0)) }
            .map { RequiredDLC(id: $0, name: data?.dlcNames[$0]) }
    }
}

// MARK: - Raw values

extension CompatibilityCategory {
    /// Skyve's `ReportType` for the category, which its snoozes store. Skyve has no report type
    /// of its own for blacklisted items or info; it reports them as stability and status.
    var skyveReportType: Int {
        switch self {
        case .stability, .blacklisted: 0
        case .successors: 1
        case .requiredPackages: 2
        case .missingDLC: 4
        case .compatibility: 5
        case .alternatives: 6
        case .status, .info: 7
        case .ambiguous: 8
        case .requiredItem: 9
        }
    }
}

/// `PackageStability` values with a meaning in the report, with the levels the shipped Skyve
/// gives them.
enum Stability {
    static let notReviewed = 0
    static let stable = 1
    static let broken = 4
    static let brokenFromPatch = 5
    static let local = 97
    static let assetNotReviewed = 98

    /// The message and severity of a stability; `nil` for one at level 0, which reports nothing.
    static func describe(_ value: Int) -> (message: String, severity: CompatibilitySeverity)? {
        switch value {
        case notReviewed: ("Skyve's catalogue hasn't reviewed it.", .info)
        case 2: ("Not enough is known about how stable it is.", .info)
        case 3: ("It has known issues.", .warning)
        case broken: ("It is broken.", .critical)
        // Skyve's Exclude level (70).
        case brokenFromPatch: ("A game update broke it.", .warning)
        case 8: ("It has known issues and gets no more updates.", .warning)
        case assetNotReviewed: ("Skyve's catalogue hasn't reviewed it.", .info)
        default: nil
        }
    }
}

/// `PackageType` values with a meaning in the report.
enum PackageType {
    static let generic = 0
    static let themeMix = 2
    static let csm = 7

    /// The mod each type needs, as Skyve adds it: music packs, theme mixes, IMT markings,
    /// Render It! presets and Prop & Font fonts.
    static let neededMod: [Int: WorkshopID] = [
        1: 2474585115,
        themeMix: 2954236385,
        3: 2140418403,
        4: 1794015399,
        5: 1094334744,
    ]
    /// The mod Skyve points a CSM re-upload to.
    static let csmSuccessor: WorkshopID = 1558438291
}

/// `StatusType` values with a meaning in the report.
enum StatusType {
    static let deprecated = 1
    static let reupload = 2
    static let causesIssues = 3
    static let savesCantLoadWithoutIt = 4
    static let testVersion = 5
    static let dependencyMod = 6
    static let sourceCodeNotAvailable = 7
    static let musicCanBeCopyrighted = 8
    static let incompleteDescription = 9
    static let sourceAvailable = 10
    static let standardMod = 11
    /// Skyve's own status for a mod not updated since the game's last update.
    static let autoDeprecated = 1002
}

/// `InteractionType` values with a meaning in the report.
enum InteractionType {
    static let successor = 1
    static let alternative = 2
    static let sameFunctionality = 3
    static let incompatibleWith = 4
    static let requirementAlternative = 5
    static let causesIssuesWith = 6
    static let requiredPackages = 7
    static let optionalPackages = 8
    static let loadAfter = 9

    /// The shipped Skyve's level for a required-packages rule, Missing dependency.
    static let requiredPackagesLevel = 40
}

/// `StatusAction` values with a meaning in the report.
enum Action {
    static let subscribeToPackages = 1
    static let requiresConfiguration = 2
    static let selectOne = 3
    static let unsubscribeThis = 4
    static let unsubscribeOther = 5
    static let switchTo = 6
    static let excludeThis = 7
    static let excludeOther = 8
    static let includeThis = 9
    static let includeOther = 10

    /// The shipped Skyve's level for an action, which a rule's own level is raised to.
    static func level(_ action: Int) -> Int {
        switch action {
        case requiresConfiguration, excludeThis, excludeOther: 60
        case unsubscribeThis, unsubscribeOther: 80
        case switchTo: 90
        case includeThis: 20
        case includeOther: 10
        default: 0
        }
    }

    /// Actions that change only the package the item is about.
    static let onThis: Set<Int> = [unsubscribeThis, excludeThis]
    /// Actions that suggest other items, so they leave out any that shouldn't be used.
    static let namingOthers: Set<Int> = [subscribeToPackages, selectOne, switchTo, includeOther]
}
