import Foundation

/// What one or more report actions write: edits to the **Current playset** and changes to the
/// **Subscription queue**, with how they read to the player.
struct CompatibilityActionPlan: Sendable, Hashable {
    /// One edit to the **Current playset**.
    enum Edit: Sendable, Hashable {
        /// Includes the package's mod, enabled, as Skyve's include-and-enable does.
        case includeMod(Package.ID)
        case excludeMod(Package.ID)
        case includeAsset(Package.ID, gamePath: String)
        case excludeAsset(Package.ID, gamePath: String)

        var package: Package.ID {
            switch self {
            case .includeMod(let id), .excludeMod(let id), .includeAsset(let id, _), .excludeAsset(let id, _): id
            }
        }

        var leavesOut: Bool {
            switch self {
            case .includeMod, .includeAsset: false
            case .excludeMod, .excludeAsset: true
            }
        }

        /// The edits that include a package's mod, enabled, and its assets.
        static func including(_ package: Package) -> [Edit] {
            (package.mod == nil ? [] : [.includeMod(package.id)]) + package.assets.map { .includeAsset(package.id, gamePath: $0.gamePath) }
        }

        /// The edits that leave out a package's mod and its assets.
        static func excluding(_ package: Package) -> [Edit] {
            (package.mod == nil ? [] : [.excludeMod(package.id)]) + package.assets.map { .excludeAsset(package.id, gamePath: $0.gamePath) }
        }

        var playsetEdit: PlaysetEdit {
            switch self {
            case .includeMod(let id): .setModEnabled(id, true)
            case .excludeMod(let id): .setModIncluded(id, false)
            case .includeAsset(_, let gamePath): .setAssetIncluded(gamePath: gamePath, true)
            case .excludeAsset(_, let gamePath): .setAssetIncluded(gamePath: gamePath, false)
            }
        }
    }

    var edits: [Edit] = []
    var subscribe: [WorkshopID] = []
    var unsubscribe: [WorkshopID] = []
    var changes: [PlannedChange] = []

    var isEmpty: Bool { edits.isEmpty && subscribe.isEmpty && unsubscribe.isEmpty }

    mutating func add(_ other: CompatibilityActionPlan) {
        edits += other.edits
        subscribe += other.subscribe
        unsubscribe += other.unsubscribe
        changes += other.changes
    }

    /// Several actions' plans as one, each change once. Where they disagree, leaving out wins:
    /// a package one action excludes or unsubscribes from isn't included or
    /// subscribed to by another.
    init(merging plans: [CompatibilityActionPlan]) {
        var all = CompatibilityActionPlan()
        for plan in plans { all.add(plan) }
        let unsubscribing = Set(all.unsubscribe)
        let leftOut = Set(all.edits.filter(\.leavesOut).map(\.package))
            .union(all.edits.map(\.package).filter { $0.workshopID.map(unsubscribing.contains) ?? false })
        edits = Self.unique(all.edits.filter { $0.leavesOut || !leftOut.contains($0.package) })
        subscribe = Self.unique(all.subscribe.filter { !unsubscribing.contains($0) })
        unsubscribe = Self.unique(all.unsubscribe)
        // Each action's plan ends with the same Apply, which is listed once.
        changes = Self.unique(all.changes)
    }

    init(edits: [Edit] = [], subscribe: [WorkshopID] = [], unsubscribe: [WorkshopID] = [], changes: [PlannedChange] = []) {
        self.edits = edits
        self.subscribe = subscribe
        self.unsubscribe = unsubscribe
        self.changes = changes
    }

    private static func unique<Element: Hashable>(_ elements: [Element]) -> [Element] {
        var seen: Set<Element> = []
        return elements.filter { seen.insert($0).inserted }
    }
}

/// What ``Core/performCompatibilityActions(_:scope:)`` wrote.
public struct CompatibilityActionOutcome: Sendable, Equatable {
    /// The save of the **Current playset**: ``FileWrite/unchanged`` when the edits changed
    /// nothing, `nil` when no action edits it.
    public var playsetWrite: FileWrite?
    /// The **Apply** of the **Current playset** that followed, or `nil` when none ran: no
    /// action edits it, or a **Pending apply** of another playset waits, which is kept.
    public var apply: Result<ApplyOutcome, ApplyFailure>?
    /// The **Subscription queue** after the items to subscribe to were queued, or `nil` when
    /// none were.
    public var subscribing: SubscriptionQueueOutcome?
    /// The **Subscription queue** after the items to unsubscribe from were queued, or `nil`
    /// when none were.
    public var unsubscribing: SubscriptionQueueOutcome?
    /// The **Workshop ids** these actions queued to unsubscribe from, empty when the queue
    /// refused them. With Skyve's ForceDownloadAndDeleteAsSoonAsRequested on, the app moves
    /// their folders to the Trash with ``Core/moveUnsubscribingToTrash(_:trash:)``, as its
    /// Workshop section does.
    public var unsubscribed: [WorkshopID] = []

    /// The Steam commands that start the downloads of the items just queued to subscribe. The
    /// app runs them with ``WorkshopSteamCommand/run(_:)``.
    public var downloads: [WorkshopSteamCommand] { subscribing?.downloads ?? [] }

    /// Whether the playset was edited but not applied, since another playset's
    /// **Pending apply** waits.
    public var isHeldByOtherPendingApply: Bool { playsetWrite != nil && apply == nil }
}

/// Why ``Core/performCompatibilityActions(_:scope:)`` stopped.
public enum CompatibilityActionFailure: Error, Sendable, Equatable {
    /// The **Current playset** couldn't be edited, so nothing was written.
    case playset(PlaysetEditFailure)
    /// The **Subscription queue** couldn't be changed. What was written before it is in the
    /// outcome.
    case queue(SubscriptionQueueFailure, written: CompatibilityActionOutcome)

    public var message: String {
        switch self {
        case .playset(let failure): failure.message
        case .queue(let failure, let written):
            written.playsetWrite == nil ? failure.message : "The current playset was saved, but the Subscription queue wasn't: \(failure.message)"
        }
    }
}

extension CompatibilityReport {
    /// The items Apply All acts on among `items`, as Skyve's Apply All runs the action of each
    /// package's top unsnoozed message: per package, the first item of its highest severity whose action
    /// writes and isn't already queued. Like Skyve's, it uses a successor only when the item
    /// names one and it is installed, so a mod is never left out before its successor arrives.
    public static func recommendedActions(among items: [CompatibilityItem]) -> [CompatibilityItem.ID] {
        let items = items.filter { !$0.isSnoozed }
        let top = items.reduce(into: [Package.ID: CompatibilitySeverity]()) { top, item in
            top[item.package] = max(top[item.package] ?? item.severity, item.severity)
        }
        var seen: Set<Package.ID> = []
        return items
            .sorted { ($1.severity, $0.packageName.localizedLowercase, $0.id) < ($0.severity, $1.packageName.localizedLowercase, $1.id) }
            .filter { item in
                guard item.severity == top[item.package], item.isInApplyAll, let preview = item.preview, !preview.isQueued else { return false }
                if case .switchTo(let successors) = preview.action {
                    guard successors.count == 1, item.related.first(where: { $0.id == successors[0] })?.isInstalled == true else { return false }
                }
                return seen.insert(item.package).inserted
            }
            .map(\.id)
    }
}

extension Core {
    /// Runs the actions of these report items, as the report reads now in `scope`: one edit of
    /// the **Current playset**, which is then applied (or held as a **Pending apply** while the
    /// game runs), then one change to the **Subscription queue** for the items to subscribe to
    /// and one for those to unsubscribe from. The playset is applied even when the edit changes
    /// nothing, since in the game files' scope a package the playset already leaves out can
    /// still load. Items that are no longer in the report, or whose action writes nothing, are
    /// skipped. An id already queued for the same change stays queued. **Required mods** are
    /// never left out. `treatingOptionalAsRequired` reads the report as
    /// ``compatibilityReport(scope:treatingOptionalAsRequired:)`` does.
    ///
    /// In **Read-only mode** it refuses and writes nothing.
    @discardableResult
    public func performCompatibilityActions(_ ids: [CompatibilityItem.ID], scope: CompatibilityScope, treatingOptionalAsRequired: Bool = false) async throws(CompatibilityActionFailure) -> CompatibilityActionOutcome {
        let playsets = await playsets()
        let report = await compatibilityReport(scope: scope, library: await library(), playsets: playsets, treatingOptionalAsRequired: treatingOptionalAsRequired)
        let wanted = Set(ids)
        let plan = CompatibilityActionPlan(merging: report.items.filter { wanted.contains($0.id) }.compactMap(\.preview?.plan))
        return try await perform(plan, playsets: playsets)
    }

    /// Writes a plan: one edit of the **Current playset**, which is then applied, then the
    /// **Subscription queue**.
    func perform(_ plan: CompatibilityActionPlan, playsets: Playsets) async throws(CompatibilityActionFailure) -> CompatibilityActionOutcome {
        var outcome = CompatibilityActionOutcome()
        if !plan.edits.isEmpty, let current = playsets.current?.name {
            do {
                let edited = try await editPlayset(named: current, plan.edits.map(\.playsetEdit))
                outcome.playsetWrite = edited.write
                outcome.apply = edited.apply
            } catch {
                throw .playset(error)
            }
            // `editPlayset` applies only a changed playset, and never over another playset's
            // Pending apply.
            let otherPending = PendingApplyStore(storage: roots.appStorage).read().map { !PlaysetsReader.sameName($0.playsetName, current) } ?? false
            if outcome.playsetWrite == .unchanged, !otherPending {
                outcome.apply = await Result { () async throws(ApplyFailure) in try await apply(playsetNamed: current, leavingOut: []) }
            }
        }
        do throws(SubscriptionQueueFailure) {
            if !plan.subscribe.isEmpty {
                outcome.subscribing = try await changeSubscriptionQueue(.subscribe(plan.subscribe), keepingQueued: true)
            }
            if !plan.unsubscribe.isEmpty {
                let unsubscribing = try await changeSubscriptionQueue(.unsubscribe(plan.unsubscribe), keepingQueued: true)
                outcome.unsubscribing = unsubscribing
                if case .refused = unsubscribing.write {} else { outcome.unsubscribed = plan.unsubscribe }
            }
        } catch {
            throw .queue(error, written: outcome)
        }
        return outcome
    }
}
