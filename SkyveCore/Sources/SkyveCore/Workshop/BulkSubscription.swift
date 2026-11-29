import Foundation

/// What a Subscribe All or Unsubscribe All of a list of Workshop ids would queue, and what it
/// leaves out, computed without writing. The app shows it for the player to confirm, then
/// passes ``change`` to ``Core/changeSubscriptionQueue(_:keepingQueued:)`` with `keepingQueued`,
/// so an id queued meanwhile stays queued.
public struct BulkSubscription: Sendable, Equatable {
    /// The change to make: every id that isn't skipped, in list order. Empty when every id is
    /// skipped.
    public var change: SubscriptionQueueChange
    /// The ids left out, each with the reason, in list order.
    public var skipped: [SkippedSubscription]
    /// Subscribe All without an imported **Compatibility snapshot**: only this app's Steam
    /// rules could flag an item.
    public var withoutSnapshot = false
}

/// A Workshop id a ``BulkSubscription`` leaves out.
public struct SkippedSubscription: Sendable, Hashable {
    public var id: WorkshopID
    public var reason: SkipReason
}

/// Why a ``BulkSubscription`` leaves an id out.
public enum SkipReason: Sendable, Hashable {
    /// Subscribe All: the package is installed already. Skyve's Subscribe All only takes the
    /// items that aren't.
    case installed
    /// The id is queued already for the same change. Asking again would take it back out, as
    /// Skyve toggles it, so a list leaves it queued.
    case queued
    /// Subscribe All: the **Compatibility report** would give the item a problem of Skyve's
    /// Unsubscribe level or above (blacklisted, broken, deprecated, a malicious author), so
    /// it shouldn't be subscribed. Skyve's Subscribe All skips these too.
    case shouldNotBeSubscribed(String)
    /// Unsubscribe All: a **Required mod**, which stays subscribed.
    case required
}

extension Core {
    /// What Subscribe All of `ids` would queue. Nothing is written.
    ///
    /// As Skyve's Subscribe All: installed packages and id 0 are left out, and so is every item
    /// the **Compatibility report**'s rules would flag at Skyve's Unsubscribe level (80) or above,
    /// judged as an item that isn't installed, from the **Compatibility snapshot** and Steam's
    /// saved item details. Skyve asks whether to skip those; this app always does.
    public func subscribeAll(_ ids: [WorkshopID]) async -> BulkSubscription {
        let library = await library()
        let installed = Set(library.packages.compactMap(\.id.workshopID))
        let queued = Set(subscriptionQueue().subscribing)
        let judge = SubscriptionJudge(core: self, library: library)
        var subscribing: [WorkshopID] = []
        var skipped: [SkippedSubscription] = []
        for id in Self.listed(ids) {
            if installed.contains(id) {
                skipped.append(SkippedSubscription(id: id, reason: .installed))
            } else if queued.contains(id) {
                skipped.append(SkippedSubscription(id: id, reason: .queued))
            } else if let problem = judge.problem(of: id) {
                skipped.append(SkippedSubscription(id: id, reason: .shouldNotBeSubscribed(problem)))
            } else {
                subscribing.append(id)
            }
        }
        return BulkSubscription(change: .subscribe(subscribing), skipped: skipped, withoutSnapshot: !judge.hasSnapshot)
    }

    /// What Unsubscribe All of `ids` would queue. Nothing is written. The **Required mods**,
    /// the **Companion mod** among them, stay subscribed, and so are left out.
    public func unsubscribeAll(_ ids: [WorkshopID]) async -> BulkSubscription {
        let library = await library()
        let required = Set(library.packages.filter(\.isRequired).compactMap(\.id.workshopID)).union([CompanionMod.workshopID])
        let queued = Set(subscriptionQueue().unsubscribing)
        var unsubscribing: [WorkshopID] = []
        var skipped: [SkippedSubscription] = []
        for id in Self.listed(ids) {
            if required.contains(id) {
                skipped.append(SkippedSubscription(id: id, reason: .required))
            } else if queued.contains(id) {
                skipped.append(SkippedSubscription(id: id, reason: .queued))
            } else {
                unsubscribing.append(id)
            }
        }
        return BulkSubscription(change: .unsubscribe(unsubscribing), skipped: skipped)
    }

    /// The ids once each, in order, without id 0.
    private static func listed(_ ids: [WorkshopID]) -> [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return ids.filter { $0.rawValue != 0 && seen.insert($0).inserted }
    }
}

/// Runs the **Compatibility report**'s rules on an item that isn't installed, as Skyve's
/// Subscribe All asks its compatibility info.
private struct SubscriptionJudge {
    let context: CompatibilityContext
    let entries: [WorkshopID: CompatibilityCatalogue.Entry]
    let workshop: URL
    var hasSnapshot: Bool { context.data != nil }

    init(core: Core, library: Library) {
        let data = CompatibilityStore(storage: core.roots.appStorage).snapshotData()
        context = CompatibilityContext(
            scope: .installed,
            library: library,
            playset: nil,
            gameSide: GameSideFiles(gameData: core.roots.gameData),
            data: data,
            steamDetails: SteamDetailsStore(storage: core.roots.appStorage).read(),
            // The report's actions are never offered here, so they need no refusal.
            refusal: nil
        )
        entries = Dictionary((data?.catalogue.packages ?? []).map { ($0.id, $0) }) { first, _ in first }
        workshop = core.roots.workshop
    }

    /// The message of the first problem at Skyve's Unsubscribe level or above, or `nil` when
    /// the item may be subscribed.
    func problem(of id: WorkshopID) -> String? {
        var builder = ItemBuilder(context: context, package: placeholder(id))
        builder.addBlacklist()
        var requiredBy: [WorkshopID: [Package]] = [:]
        let entry = entries[id]
        if let entry {
            builder.addSnapshotRules(entry, requiredBy: &requiredBy)
        } else {
            builder.addSteamRules(id, requiredBy: &requiredBy)
        }
        // Stability is judged below, by the levels the shipped Skyve gives it.
        let flagged = builder.items.filter { $0.severity == .critical && !$0.id.hasSuffix("#stability") }
        if let problem = flagged.first?.message { return problem }
        guard let entry else { return nil }
        if let problem = Self.stabilityProblems[entry.stability] { return problem }
        // Skyve keeps a deprecated status at its own level when the successor is in use, as an
        // Unsubscribe; the report only shows that for an item in use.
        let succeeded = entry.statuses.contains { status in
            status.type == StatusType.deprecated && status.notification >= Self.unsubscribeLevel
                && status.packages.contains(where: context.isInUse)
        }
        if succeeded { return "It is deprecated, and its successor is in use." }
        return nil
    }

    /// Skyve's Unsubscribe notification level.
    static let unsubscribeLevel = 80

    /// The stabilities the shipped Skyve rates at its Unsubscribe level or above: Broken (80)
    /// and Incompatible (99, at 80). BrokenFromPatch is at its Exclude level (70).
    static let stabilityProblems: [Int: String] = [
        Stability.broken: "It is broken.",
        99: "It is incompatible with the game.",
    ]

    /// The item as a package that isn't installed or in use: no mod, no assets.
    private func placeholder(_ id: WorkshopID) -> Package {
        let folder = workshop.appending(path: id.description, directoryHint: .isDirectory)
        return Package(
            id: .workshop(id), source: .workshop, folder: folder, path: folder.path(percentEncoded: false),
            relativePath: id.description, gamePath: "", mod: nil, modState: nil, assets: [], size: 0,
            isRequired: false, workshopItem: nil
        )
    }
}
