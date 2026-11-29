import Foundation

/// The report items about one package.
struct ItemBuilder {
    let context: CompatibilityContext
    let package: Package
    private(set) var items: [CompatibilityItem] = []

    init(context: CompatibilityContext, package: Package) {
        self.context = context
        self.package = package
    }

    private var workshopID: WorkshopID? { package.id.workshopID }

    private var isInUse: Bool { context.isInUse(package) }

    private var name: String {
        workshopID.flatMap(context.name(of:)) ?? package.mod?.name ?? package.relativePath
    }

    // MARK: Rules

    mutating func addBlacklist() {
        guard context.isBlacklisted(package) else { return }
        add(
            .blacklisted, .critical, .snapshot, "blacklist",
            "Skyve's catalogue blacklists it, so Skyve never loads it.",
            rule: (SnoozeRuleType.blacklisted, 0),
            action: workshopID == nil ? .exclude : .unsubscribe
        )
    }

    mutating func addSnapshotRules(_ entry: CompatibilityCatalogue.Entry, requiredBy: inout [WorkshopID: [Package]]) {
        let isMaliciousAuthor = context.author(entry.authorID)?.isMalicious == true
        // Like Skyve, the stability isn't reported when Steam marks the item incompatible or its
        // author is marked malicious, which say more.
        if !isMaliciousAuthor, !context.isMarkedIncompatible(entry.id), let (message, severity) = Stability.describe(entry.stability) {
            let isBroken = entry.stability == Stability.broken
            add(
                .stability, severity, .snapshot, "stability", message, note: entry.note,
                rule: (entry.stability, isBroken ? Action.unsubscribeThis : 0),
                action: isBroken ? suggestedAction(Action.unsubscribeThis, packages: []) : nil
            )
        }
        for (index, status) in entry.statuses.enumerated() {
            addStatus(status, key: "status\(index)")
        }
        for (index, interaction) in entry.interactions.enumerated() {
            addInteraction(interaction, key: "interaction\(index)", requiredBy: &requiredBy)
        }
        addTypeRules(type: entry.type, statuses: entry.statuses, interactions: entry.interactions, source: .snapshot, requiredBy: &requiredBy)
        if package.mod != nil, entry.type == PackageType.generic {
            addWorkshopModChecks(statuses: entry.statuses, hasSourceLink: entry.hasSourceLink, isMaliciousAuthor: isMaliciousAuthor, source: .snapshot)
        }
        if isInUse {
            let missing = context.missingDLCs(entry.requiredDLCs)
            if !missing.isEmpty {
                add(.missingDLC, .missingDependency, .snapshot, "dlc", "It needs DLC that isn't available.", dlcs: missing, rule: (SnoozeRuleType.missingDLC, 0))
            }
        }
        if let author = context.author(entry.authorID) {
            if author.isMalicious {
                add(.info, .critical, .snapshot, "author", "Its author is marked as malicious.", rule: (Stability.broken, Action.unsubscribeThis), reportType: CompatibilityCategory.stability.skyveReportType, action: isInUse ? .unsubscribe : nil)
            } else if author.isRetired, package.mod != nil {
                add(.stability, .caution, .snapshot, "author", "Its author has retired, so it may get no more fixes.", rule: (SnoozeRuleType.authorRetired, 0))
            }
        }
    }

    private mutating func addStatus(_ status: CompatibilityCatalogue.Rule, key: String, source: CompatibilitySource = .snapshot) {
        guard ![StatusType.sourceAvailable, StatusType.standardMod].contains(status.type),
              let severity = CompatibilitySeverity(notification: status.notification)
        else { return }
        if status.type == StatusType.dependencyMod {
            guard isInUse, !isNeededByOthers else { return }
        }
        var packages = status.packages
        var category: CompatibilityCategory
        var message: String
        /// Set when a case decides the action itself; otherwise it comes from the final list.
        var decidedAction: CompatibilityAction??

        switch status.type {
        case StatusType.deprecated where status.action == Action.switchTo && !packages.isEmpty:
            if let successor = packages.flatMap(successorsOrSelf).first(where: context.isInUse) {
                guard isInUse else { return }
                add(
                    .successors, severity, source, key,
                    "It is succeeded by \(context.name(of: successor) ?? "another item"), which is in use.",
                    note: status.note, related: context.related([successor]), rule: (status.type, status.action), action: .unsubscribe
                )
                return
            }
            packages = Self.unique(packages.flatMap(successorsOrSelf)).filter { !context.shouldNotBeUsed($0) }
            guard !packages.isEmpty else { return }
            category = .successors
            message = "It is deprecated. Use its successor instead."
            decidedAction = .some(isInUse ? .switchTo(packages) : nil)
        case StatusType.deprecated:
            category = packages.isEmpty ? .stability : .successors
            message = "It is deprecated."
        case StatusType.reupload:
            category = .ambiguous
            message = "It is a re-upload of another item."
        case StatusType.causesIssues:
            category = .stability
            message = "It causes issues."
        case StatusType.savesCantLoadWithoutIt:
            category = .stability
            message = "Saves that use it can't load without it."
        case StatusType.testVersion:
            category = .info
            message = "It is a test version."
        case StatusType.dependencyMod:
            category = .status
            message = "It is only a dependency, and no installed item needs it."
        case StatusType.musicCanBeCopyrighted:
            category = .status
            message = "Its music may be copyrighted, so streams and videos may be flagged."
        case StatusType.sourceCodeNotAvailable, StatusType.incompleteDescription:
            category = .ambiguous
            message = status.type == StatusType.sourceCodeNotAvailable ? "Its source code isn't available." : "Its description is incomplete."
        case StatusType.autoDeprecated:
            category = .stability
            message = "It hasn't been updated since the game's last update in June 2023."
        default:
            category = .status
            message = "Skyve's catalogue flags it."
        }
        if Action.namingOthers.contains(status.action) {
            packages = Self.unique(packages).filter { !context.shouldNotBeUsed($0) }
            // Like Skyve, a suggestion left with nothing to suggest is dropped.
            guard !packages.isEmpty else { return }
        }
        let action = decidedAction ?? suggestedAction(status.action, packages: packages)
        add(
            category, severity, source, key, message, note: status.note, related: context.related(packages), rule: (status.type, status.action),
            isInApplyAll: status.type != StatusType.incompleteDescription, action: action
        )
    }

    private mutating func addInteraction(_ interaction: CompatibilityCatalogue.Rule, key: String, source: CompatibilitySource = .snapshot, requiredBy: inout [WorkshopID: [Package]]) {
        let type = interaction.type
        guard ![InteractionType.successor, InteractionType.requirementAlternative, InteractionType.loadAfter].contains(type),
              let severity = CompatibilitySeverity(notification: type == InteractionType.optionalPackages ? optionalLevel(interaction.action) : interaction.notification)
        else { return }
        var packages = interaction.packages.filter { $0 != workshopID }
        let category: CompatibilityCategory
        let message: String
        var decidedAction: CompatibilityAction??

        switch type {
        case InteractionType.sameFunctionality, InteractionType.incompatibleWith, InteractionType.causesIssuesWith:
            guard isInUse else { return }
            packages = packages.filter(context.isInUse)
            category = .compatibility
            message = switch type {
            case InteractionType.sameFunctionality: "It does the same as another item in use."
            case InteractionType.incompatibleWith: "It is incompatible with another item in use."
            default: "It causes issues with another item in use."
            }
        case InteractionType.requiredPackages, InteractionType.optionalPackages:
            guard isInUse else { return }
            packages = packages.flatMap(successorsOrSelf).filter { !context.isSatisfied($0) }
            packages.removeAll(where: context.shouldNotBeUsed)
            guard !packages.isEmpty else { return }
            if type == InteractionType.requiredPackages {
                for id in packages { requiredBy[id, default: []].append(package) }
            }
            category = .requiredPackages
            message = type == InteractionType.requiredPackages ? "It needs items that aren't in use." : "It works better with items that aren't in use."
            packages = Self.unique(packages)
            decidedAction = .include(packages)
        case InteractionType.alternative:
            category = .alternatives
            message = "Other items do the same."
        default:
            category = .compatibility
            message = "Skyve's catalogue flags how it works with other items."
        }
        if Action.namingOthers.contains(interaction.action) {
            packages = Self.unique(packages).filter { !context.shouldNotBeUsed($0) }
        }
        guard !packages.isEmpty else { return }
        let action = decidedAction ?? suggestedAction(interaction.action, packages: packages)
        add(
            category, severity, source, key, message, note: interaction.note, related: context.related(packages),
            rule: (interaction.type, interaction.action), reportType: type == InteractionType.optionalPackages ? optionalPackagesReportType : nil, action: action
        )
    }

    /// This app's own rules, from Steam's public data, for a Workshop package the snapshot
    /// doesn't review.
    mutating func addSteamRules(_ id: WorkshopID, requiredBy: inout [WorkshopID: [Package]]) {
        let details = context.steamFile(id)
        let cached = context.steamMod(id)
        let title = (details?.title ?? cached?.name ?? "").lowercased()
        let tags = Set((details?.tags ?? []) + (cached?.tags ?? [])).map { $0.lowercased() }

        if isInUse, let required = cached?.requiredItems {
            let missing = required.filter { $0 != id && !context.isSatisfied($0) && !context.shouldNotBeUsed($0) }
            if !missing.isEmpty {
                for item in missing { requiredBy[item, default: []].append(package) }
                add(
                    .requiredPackages, .missingDependency, .steam, "steam-required",
                    "Its Steam page lists required items that aren't in use.",
                    related: context.related(missing), rule: (InteractionType.requiredPackages, Action.subscribeToPackages), action: .include(missing)
                )
            }
        }
        if tags.contains("broken") || title.contains(Self.brokenWording) {
            add(.stability, .critical, .steam, "steam-broken", "Its Steam page says it is broken.", rule: (Stability.broken, Action.unsubscribeThis), action: suggestedAction(Action.unsubscribeThis, packages: []))
        } else if title.contains(Self.deprecationWording) {
            add(.stability, .warning, .steam, "steam-deprecated", "Its Steam title says it is deprecated or no longer maintained.", rule: (StatusType.deprecated, 0))
        }
        if tags.contains("incompatible") || cached?.isIncompatible == true {
            add(.compatibility, .warning, .steam, "steam-incompatible", "Steam marks it incompatible.", rule: (SnoozeRuleType.incompatible, 0), reportType: CompatibilityCategory.stability.skyveReportType)
        }
        // What Skyve's automatic review says of an item its catalogue doesn't have.
        let notReviewed = package.mod == nil ? Stability.assetNotReviewed : Stability.notReviewed
        if let (message, severity) = Stability.describe(notReviewed) {
            add(.stability, severity, .steam, "not-reviewed", message, rule: (notReviewed, 0))
        }
        if title.contains("theme mix") {
            addTypeRules(type: PackageType.themeMix, statuses: [], interactions: [], source: .steam, requiredBy: &requiredBy)
        }
        if package.mod != nil {
            addWorkshopModChecks(statuses: [], hasSourceLink: false, isMaliciousAuthor: false, source: .steam)
        }
    }

    /// The rules Skyve adds for a package's type: a CSM re-upload points to its successor, and
    /// music packs, theme mixes, IMT markings, Render It! presets and fonts need their mod.
    private mutating func addTypeRules(type: Int, statuses: [CompatibilityCatalogue.Rule], interactions: [CompatibilityCatalogue.Rule], source: CompatibilitySource, requiredBy: inout [WorkshopID: [Package]]) {
        if type == PackageType.csm, !statuses.contains(where: { $0.type == StatusType.reupload }) {
            addStatus(CompatibilityCatalogue.Rule(type: StatusType.reupload, action: Action.switchTo, packages: [PackageType.csmSuccessor], notification: 50), key: "type-reupload", source: source)
        }
        if let mod = PackageType.neededMod[type], !interactions.contains(where: { $0.type == InteractionType.requiredPackages }) {
            addInteraction(
                CompatibilityCatalogue.Rule(type: InteractionType.requiredPackages, action: Action.subscribeToPackages, packages: [mod], notification: 40),
                key: "type-required", source: source, requiredBy: &requiredBy
            )
        }
    }

    /// Skyve's checks of an ordinary Workshop mod: that its source is published, that its
    /// description says what it does, and that it was updated since the game's last update.
    private mutating func addWorkshopModChecks(statuses: [CompatibilityCatalogue.Rule], hasSourceLink: Bool, isMaliciousAuthor: Bool, source: CompatibilitySource) {
        guard let workshopID else { return }
        let types = Set(statuses.map(\.type))
        let isTestVersion = types.contains(StatusType.testVersion)
        if !isTestVersion, !types.contains(StatusType.sourceAvailable), !types.contains(StatusType.sourceCodeNotAvailable), !hasSourceLink {
            addStatus(CompatibilityCatalogue.Rule(type: StatusType.sourceCodeNotAvailable, action: 0, notification: 50), key: "no-source", source: source)
        }
        if !isTestVersion, !types.contains(StatusType.incompleteDescription),
           let description = context.steamMod(workshopID)?.description, Self.wordCount(description) <= 30 {
            addStatus(CompatibilityCatalogue.Rule(type: StatusType.incompleteDescription, action: Action.unsubscribeThis, notification: 30), key: "short-description", source: source)
        }
        if !isMaliciousAuthor, !types.contains(StatusType.deprecated),
           let updated = context.steamFile(workshopID)?.timeUpdated ?? context.steamMod(workshopID)?.updated,
           updated < Self.lastGameUpdate, context.now.timeIntervalSince(updated) > 365 * 24 * 60 * 60 {
            addStatus(CompatibilityCatalogue.Rule(type: StatusType.autoDeprecated, action: 0, notification: 10), key: "auto-deprecated", source: source)
        }
    }

    /// The game's last update, 12 June 2023, which Skyve compares a mod's last update with.
    static let lastGameUpdate = Date(timeIntervalSince1970: 1_686_528_000)

    /// The words in a text, as Skyve counts them: each run of word characters, with an
    /// apostrophe and more word characters after it counting as one.
    static func wordCount(_ text: String) -> Int {
        text.matches(of: /\b\w+(?:'\w+)?\b/).count
    }

    /// A local package that is a copy of a Workshop item the catalogue reviews, found by its
    /// mod's file name, as Skyve finds it.
    mutating func addLocalCopy(of entry: CompatibilityCatalogue.Entry) {
        add(
            .stability, .caution, .snapshot, "local-copy",
            "It is a local copy of \(context.name(of: entry.id) ?? "a Workshop item"), which Skyve's catalogue reviews.",
            related: context.related([entry.id]), rule: (Stability.local, 0)
        )
    }

    mutating func addRequiredBy(_ requirers: [Package]) {
        let names = requirers.map { ItemBuilder(context: context, package: $0).name }
        add(
            .requiredItem, .info, .snapshot, "required-by",
            "\(names.formatted(.list(type: .and))) \(names.count == 1 ? "needs" : "need") it, but it isn't in use.",
            rule: (SnoozeRuleType.requiredBy, Action.includeThis),
            action: .includeThis
        )
    }

    /// A `[BROKEN]` or `(broken …)` tag in a title. The bare word isn't enough: assets are
    /// named "Broken Fences".
    private static var brokenWording: Regex<Substring> { /[\[(]\s*broken\b/ }
    /// A tag such as `[DEPRECATED]` or `(outdated)`, or "no longer maintained", which authors put
    /// in a title when they retire an item.
    private static var deprecationWording: Regex<(Substring, Substring?, Substring?)> {
        /[\[(]\s*(deprecated|obsolete|outdated|discontinued|abandoned|unmaintained)\b|\bno longer (maintained|supported|updated)\b/
    }

    // MARK: Helpers

    /// Whether another installed package needs this one, in use or not, as Skyve checks before
    /// it calls an item only a dependency. A requirement counts when it names this package or
    /// an item this package succeeds. Skyve reads only Steam's required items; the snapshot's
    /// count here too, so an item something needs is never called unneeded.
    private var isNeededByOthers: Bool {
        guard let workshopID else { return false }
        func namesThis(_ required: WorkshopID) -> Bool {
            required == workshopID || context.requirements.successors(of: required).contains(workshopID)
        }
        return context.library.packages.contains { other in
            guard other.id != package.id, let otherID = other.id.workshopID else { return false }
            let fromSnapshot = context.entry(otherID)?.interactions.contains { $0.type == InteractionType.requiredPackages && $0.packages.contains(where: namesThis) } ?? false
            return fromSnapshot || context.steamMod(otherID)?.requiredItems.contains(where: namesThis) == true
        }
    }

    /// The level Skyve gives an optional-packages rule: none of its own, or a missing required
    /// item's when the player treats optional items as required, raised to its action's level.
    private func optionalLevel(_ action: Int) -> Int {
        max(context.treatsOptionalAsRequired ? InteractionType.requiredPackagesLevel : 0, Action.level(action))
    }

    /// The ids in their first order, each once.
    private static func unique(_ ids: [WorkshopID]) -> [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return ids.filter { seen.insert($0).inserted }
    }

    private func successorsOrSelf(_ id: WorkshopID) -> [WorkshopID] {
        let successors = context.requirements.successors(of: id)
        return successors.isEmpty ? [id] : successors
    }

    /// The suggestion for a raw `StatusAction`. An action on this package alone is only
    /// suggested while the package is in use.
    private func suggestedAction(_ raw: Int, packages: [WorkshopID]) -> CompatibilityAction? {
        if Action.onThis.contains(raw), !isInUse { return nil }
        return switch raw {
        case Action.subscribeToPackages, Action.includeOther: packages.isEmpty ? nil : .include(packages)
        case Action.requiresConfiguration: .configure
        case Action.selectOne: .selectOne
        case Action.unsubscribeThis: workshopID == nil ? .exclude : .unsubscribe
        case Action.switchTo: packages.isEmpty ? nil : .switchTo(packages)
        case Action.excludeThis: .exclude
        case Action.includeThis: .includeThis
        case Action.unsubscribeOther: packages.isEmpty ? nil : .unsubscribeOthers(packages)
        case Action.excludeOther: packages.isEmpty ? nil : .excludeOthers(packages)
        default: nil
        }
    }

    private mutating func add(
        _ category: CompatibilityCategory,
        _ severity: CompatibilitySeverity,
        _ source: CompatibilitySource,
        _ key: String,
        _ message: String,
        note: String = "",
        related: [RelatedItem] = [],
        dlcs: [RequiredDLC] = [],
        rule: (type: Int, action: Int),
        reportType: Int? = nil,
        isInApplyAll: Bool = true,
        action: CompatibilityAction? = nil
    ) {
        let snooze = workshopID.map { id in
            CompatibilitySnooze(workshopID: id.rawValue, reportType: reportType ?? category.skyveReportType, statusType: rule.type, statusAction: rule.action)
        }
        let isSnoozed = snooze.map(context.snoozes.contains) ?? false
        items.append(CompatibilityItem(
            id: "\(package.path)#\(key)",
            package: package.id,
            packageName: name,
            category: category,
            severity: severity,
            source: source,
            message: message,
            note: note.isEmpty ? nil : note,
            related: related,
            dlcs: dlcs,
            action: action,
            isSnoozed: isSnoozed,
            snooze: snooze,
            isInApplyAll: isInApplyAll,
            preview: action.flatMap(preview)
        ))
    }

    // MARK: Plans

    /// What `action` would write, or `nil` when it writes nothing: it changes nothing, it would
    /// leave out a **Required mod**, or it edits the **Current playset** when there is none.
    private func preview(_ action: CompatibilityAction) -> CompatibilityActionPreview? {
        let leavesOut: Bool
        var plan = CompatibilityActionPlan()
        switch action {
        case .exclude:
            leavesOut = true
            plan.add(excluding(package))
        case .unsubscribeOthers(let ids):
            leavesOut = false
            for id in ids where context.installedPackage(id)?.isRequired != true {
                plan.add(unsubscribing(id))
            }
        case .excludeOthers(let ids):
            leavesOut = false
            for package in ids.compactMap(context.installedPackage) where !package.isRequired {
                plan.add(excluding(package))
            }
        case .unsubscribe:
            leavesOut = true
            plan.add(unsubscribing())
        case .switchTo(let successors):
            leavesOut = true
            guard let successor = successors.first else { return nil }
            plan.add(excluding(package))
            plan.add(including(successor))
        case .include(let ids):
            leavesOut = false
            for id in ids { plan.add(including(id)) }
        case .includeThis:
            leavesOut = false
            plan.add(including(package))
        case .selectOne, .configure:
            return nil
        }
        if leavesOut, package.isRequired { return nil }
        if !plan.edits.isEmpty, context.currentPlaysetName == nil { return nil }
        guard !plan.isEmpty else { return nil }
        if !plan.edits.isEmpty {
            plan.changes.append(PlannedChange(file: "Game-side files", change: "Apply \(context.currentPlaysetName ?? "the current playset"), with any other change it holds"))
        }
        let isQueued = plan.edits.isEmpty && context.queue.map { queue in
            plan.subscribe.allSatisfy { queue.change(of: $0) == .subscribes } && plan.unsubscribe.allSatisfy { queue.change(of: $0) == .unsubscribes }
        } == true
        return CompatibilityActionPreview(action: action, refusal: context.refusal, isQueued: isQueued, plan: plan)
    }

    private var playsetFile: String { "Profiles/\(context.currentPlaysetName ?? "Playset").json" }

    private func displayName(_ package: Package) -> String {
        ItemBuilder(context: context, package: package).name
    }

    private func excluding(_ package: Package) -> CompatibilityActionPlan {
        var plan = CompatibilityActionPlan(edits: CompatibilityActionPlan.Edit.excluding(package))
        if package.mod != nil {
            plan.changes.append(PlannedChange(file: playsetFile, change: "Remove \(displayName(package))"))
        }
        if !package.assets.isEmpty {
            let count = package.assets.count
            plan.changes.append(PlannedChange(file: playsetFile, change: "Remove \(count) \(count == 1 ? "asset" : "assets") of \(displayName(package))"))
        }
        return plan
    }

    private func unsubscribing() -> CompatibilityActionPlan {
        guard let workshopID else { return excluding(package) }
        return unsubscribing(workshopID)
    }

    private func unsubscribing(_ id: WorkshopID) -> CompatibilityActionPlan {
        let name = context.name(of: id).map { " (\($0))" } ?? ""
        return CompatibilityActionPlan(
            unsubscribe: [id],
            changes: [PlannedChange(file: SubscriptionQueue.transferFileName, change: "Unsubscribe from \(id)\(name) at the next game start")]
        )
    }

    private func including(_ id: WorkshopID) -> CompatibilityActionPlan {
        if let package = context.installedPackage(id) {
            return including(package)
        }
        let name = context.name(of: id).map { " (\($0))" } ?? ""
        return CompatibilityActionPlan(
            subscribe: [id],
            changes: [PlannedChange(file: SubscriptionQueue.transferFileName, change: "Subscribe to \(id)\(name) at the next game start")]
        )
    }

    private func including(_ package: Package) -> CompatibilityActionPlan {
        var plan = CompatibilityActionPlan(edits: CompatibilityActionPlan.Edit.including(package))
        if package.mod != nil {
            plan.changes.append(PlannedChange(file: playsetFile, change: "Add \(displayName(package)), enabled"))
        }
        if !package.assets.isEmpty {
            plan.changes.append(PlannedChange(file: playsetFile, change: "Add the assets of \(displayName(package))"))
        }
        return plan
    }
}
