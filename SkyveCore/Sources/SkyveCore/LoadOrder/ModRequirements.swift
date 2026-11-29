/// What the **Compatibility snapshot** says each Workshop item needs: the items it requires,
/// and the items it must load after. For an item the snapshot doesn't review, the required
/// items listed in Wine Skyve's cache of its Steam page.
///
/// The **Load order**, its problems check, the **Compatibility report** and a
/// **Troubleshooting session**'s pairing of mods all read it, so they agree on what meets a need.
struct ModRequirements {
    private let entries: [WorkshopID: CompatibilityCatalogue.Entry]
    private let steamMods: WineSkyveSteamMods?
    /// The items a test-version status links, recorded both ways.
    private let groups: [WorkshopID: [WorkshopID]]

    /// Whether a snapshot was imported. Without one, no item needs anything.
    var hasSnapshot: Bool { !entries.isEmpty || steamMods != nil }

    init(data: SnapshotData?) {
        entries = Dictionary((data?.catalogue.packages ?? []).map { ($0.id, $0) }) { first, _ in first }
        steamMods = data?.steamMods
        var groups: [WorkshopID: [WorkshopID]] = [:]
        for entry in data?.catalogue.packages ?? [] {
            for status in entry.statuses where status.type == StatusType.testVersion {
                for other in status.packages where other != entry.id {
                    groups[entry.id, default: []].append(other)
                    groups[other, default: []].append(entry.id)
                }
            }
        }
        self.groups = groups.mapValues(Self.unique)
    }

    /// The items `id` needs in use, never itself.
    func required(by id: WorkshopID) -> [WorkshopID] {
        let ids = if let entry = entries[id] {
            entry.interactions.filter { $0.type == InteractionType.requiredPackages }.flatMap(\.packages)
        } else {
            steamMods?.items[id]?.requiredItems ?? []
        }
        return Self.unique(ids.filter { $0 != id })
    }

    /// The items `id` must load after when they are installed, never itself.
    func loadsAfter(_ id: WorkshopID) -> [WorkshopID] {
        let ids = entries[id]?.interactions.filter { $0.type == InteractionType.loadAfter }.flatMap(\.packages) ?? []
        return Self.unique(ids.filter { $0 != id })
    }

    /// The items the snapshot says replace `id`, each chain followed to its end, as the
    /// **Compatibility report** reads them: a required item is met by one of them too.
    func successors(of id: WorkshopID) -> [WorkshopID] {
        successorChain(of: id).filter { nextSuccessors($0).isEmpty }
    }

    /// Every item on the chains of successors from `id`, nearest first, never `id` itself.
    private func successorChain(of id: WorkshopID) -> [WorkshopID] {
        var seen: Set<WorkshopID> = [id]
        var queue = nextSuccessors(id)
        var chain: [WorkshopID] = []
        while !queue.isEmpty {
            let candidate = queue.removeFirst()
            guard seen.insert(candidate).inserted else { continue }
            chain.append(candidate)
            queue += nextSuccessors(candidate)
        }
        return chain
    }

    private func nextSuccessors(_ id: WorkshopID) -> [WorkshopID] {
        entries[id]?.statuses.first { $0.type == StatusType.deprecated && $0.action == Action.switchTo }?.packages ?? []
    }

    /// `id` and its **Stand-in**s, the items that count as `id` when a mod needs it or must
    /// load after it, as Skyve finds them: the items grouped with it (a test version and its
    /// stable release, either way round), and every successor of each along its chain.
    func standIns(for id: WorkshopID) -> [WorkshopID] {
        let grouped = [id] + (groups[id] ?? [])
        return Self.unique(grouped + grouped.flatMap(successorChain(of:)))
    }

    /// Whether the snapshot marks `id` as a standard mod, which Skyve never troubleshoots.
    func isStandardMod(_ id: WorkshopID) -> Bool {
        entries[id]?.statuses.contains { $0.type == StatusType.standardMod } ?? false
    }

    func name(of id: WorkshopID) -> String? {
        if let name = entries[id]?.name, !name.isEmpty { return name }
        if let name = steamMods?.items[id]?.name, !name.isEmpty { return name }
        return nil
    }

    private static func unique(_ ids: [WorkshopID]) -> [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
