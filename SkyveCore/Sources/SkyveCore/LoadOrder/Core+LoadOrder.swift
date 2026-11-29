import Foundation

/// The order in which the game loads the installed **Mods**, as Skyve computes it from what the
/// **Compatibility snapshot** says they need, and where the **Current playset** breaks it.
/// Reading it never writes.
public struct LoadOrder: Sendable, Equatable {
    /// Every installed **Mod**, the one that loads first first.
    public var mods: [LoadOrderEntry]
    /// Whether a **Compatibility snapshot** was imported. Without one no mod needs another, so
    /// every mod is level and keeps Skyve's listing order.
    public var hasSnapshot: Bool
    /// The **Current playset** the problems are for, or `nil` when there is none.
    public var playsetName: String?
    /// Where the **Current playset** breaks the order, mod by mod.
    public var problems: [LoadOrderProblem]
}

/// One **Mod**'s place in the ``LoadOrder``.
public struct LoadOrderEntry: Sendable, Equatable, Identifiable {
    public var package: Package.ID
    public var name: String
    /// 1 for the mod that loads first.
    public var position: Int
    /// The installed mods it requires, or a **Stand-in** for one. Each moves up the order,
    /// though one that must load after something else can still come before it, as in Skyve.
    public var requires: [Package.ID]
    /// The installed mods it must load after, or a **Stand-in** for one.
    public var loadsAfter: [Package.ID]
    /// The `LoadOrder` Skyve last wrote for it in `ModConfig.xml`, higher loading earlier, or
    /// `nil` when the file has no entry for it.
    public var recordedLoadOrder: Int?

    public var id: Package.ID { package }
}

/// How the **Current playset** breaks the ``LoadOrder``.
public enum LoadOrderProblem: Sendable, Hashable {
    /// A mod the playset uses needs an item the playset doesn't use, installed or not.
    case missingRequiredItem(mod: Package.ID, required: RelatedItem)
    /// By the order Skyve last wrote in `ModConfig.xml`, a mod the playset uses loads before an
    /// item it must load after.
    case loadsTooEarly(mod: Package.ID, mustLoadAfter: Package.ID)

    /// The mod with the problem.
    public var mod: Package.ID {
        switch self {
        case .missingRequiredItem(let mod, _), .loadsTooEarly(let mod, _): mod
        }
    }
}

extension Core {
    /// The ``LoadOrder`` of the installed **Mods**, with the problems of the **Current playset**.
    public func loadOrder() async -> LoadOrder {
        let files = GameSideFiles(gameData: roots.gameData)
        let library = LibraryScan(roots: roots).library().joined(with: files)
        let playsets = PlaysetsReader(roots: roots, library: LibraryIndex(library)).read()
        let requirements = ModRequirements(data: CompatibilityStore(storage: roots.appStorage).snapshotData())
        return LoadOrderBuilder(library: library, files: files, requirements: requirements).order(for: playsets.current)
    }
}

/// Skyve's load order, read for behaviour: every mod starts level; each item a mod requires,
/// and what that one requires in turn, moves up a step; then a mod that must load after others
/// moves to just after the earliest of them, a few passes over. Mods level with each other keep
/// Skyve's listing order. A required or earlier item is found through its stand-ins, as Skyve
/// does: the item, its group and their successors (``ModRequirements/standIns(for:)``).
struct LoadOrderBuilder {
    let library: Library
    let files: GameSideFiles
    let requirements: ModRequirements

    private static let level = 1000
    private static let requiredStep = 100
    private static let deepestRequirement = 100
    private static let loadAfterPasses = 10

    func order(for playset: Playset?) -> LoadOrder {
        let mods = library.packages.filter { $0.mod != nil }.sorted(by: Self.skyveOrder)
        var index: [WorkshopID: Int] = [:]
        for (slot, package) in mods.enumerated() {
            if let id = package.id.workshopID, index[id] == nil { index[id] = slot }
        }
        func installed(_ ids: [WorkshopID], except slot: Int) -> [Int] {
            ids.compactMap { index[$0] }.filter { $0 != slot }
        }
        /// The installed stand-ins of each of `ids`, each slot once.
        func standIns(_ ids: [WorkshopID], except slot: Int) -> [Int] {
            var seen: Set<Int> = []
            return installed(ids.flatMap(requirements.standIns), except: slot).filter { seen.insert($0).inserted }
        }

        var weights = Array(repeating: Self.level, count: mods.count)
        // `path` holds the mods already raised on the way here, so items that require each
        // other in a cycle stop instead of raising each other to the depth limit.
        func raise(_ id: WorkshopID, from origin: Int, path: Set<Int>) {
            guard path.count <= Self.deepestRequirement else { return }
            for slot in standIns([id], except: origin) where !path.contains(slot) {
                weights[slot] += Self.requiredStep
                guard let found = mods[slot].id.workshopID else { continue }
                for required in requirements.required(by: found) {
                    raise(required, from: slot, path: path.union([slot]))
                }
            }
        }
        for (slot, package) in mods.enumerated() {
            guard let id = package.id.workshopID else { continue }
            for required in requirements.required(by: id) {
                raise(required, from: slot, path: [slot])
            }
        }
        for _ in 0..<Self.loadAfterPasses {
            var changed = false
            for (slot, package) in mods.enumerated() {
                guard let id = package.id.workshopID else { continue }
                let after = standIns(requirements.loadsAfter(id), except: slot)
                guard let earliest = after.map({ weights[$0] }).min(), weights[slot] != earliest - 1 else { continue }
                weights[slot] = earliest - 1
                changed = true
            }
            if !changed { break }
        }

        let ordered = mods.indices.sorted { (weights[$1], $0) < (weights[$0], $1) }
        let entries = ordered.enumerated().map { position, slot in
            let package = mods[slot]
            let id = package.id.workshopID
            return LoadOrderEntry(
                package: package.id,
                name: package.mod?.name ?? package.folder.lastPathComponent,
                position: position + 1,
                requires: id.map { standIns(requirements.required(by: $0), except: slot).map { mods[$0].id } } ?? [],
                loadsAfter: id.map { standIns(requirements.loadsAfter($0), except: slot).map { mods[$0].id } } ?? [],
                recordedLoadOrder: recordedOrder(package)
            )
        }
        return LoadOrder(
            mods: entries,
            hasSnapshot: requirements.hasSnapshot,
            playsetName: playset?.name,
            problems: playset.map { problems(in: $0, mods: mods, index: index) } ?? []
        )
    }

    private func problems(in playset: Playset, mods: [Package], index: [WorkshopID: Int]) -> [LoadOrderProblem] {
        // An Apply forces the Required mods on, so they are in use whatever the playset says. A
        // package of assets alone is in use when the playset includes any of its assets.
        let enabled = Set(playset.mods.filter(\.isEnabled).compactMap(\.package))
        let usedAssets = Set(playset.assets.compactMap(\.package))
        let inUse = Set(library.packages.filter { package in
            package.mod == nil ? usedAssets.contains(package.id) : package.isRequired || enabled.contains(package.id)
        }.map(\.id))
        let installedIDs = Set(library.packages.compactMap(\.id.workshopID))
        func isUsed(_ id: WorkshopID) -> Bool {
            requirements.standIns(for: id).contains { inUse.contains(.workshop($0)) }
        }

        var problems: [LoadOrderProblem] = []
        for package in mods where inUse.contains(package.id) {
            guard let id = package.id.workshopID else { continue }
            for required in requirements.required(by: id) where !isUsed(required) {
                problems.append(.missingRequiredItem(
                    mod: package.id,
                    required: RelatedItem(id: required, name: requirements.name(of: required), isInstalled: installedIDs.contains(required))
                ))
            }
            guard let order = recordedOrder(package) else { continue }
            var seen: Set<Int> = []
            for earlier in requirements.loadsAfter(id).flatMap(requirements.standIns) {
                guard let slot = index[earlier], mods[slot].id != package.id, seen.insert(slot).inserted, inUse.contains(mods[slot].id),
                      let earlierOrder = recordedOrder(mods[slot]), order > earlierOrder
                else { continue }
                problems.append(.loadsTooEarly(mod: package.id, mustLoadAfter: mods[slot].id))
            }
        }
        return problems
    }

    /// The order Skyve lists mods in, which mods level with each other keep: the game's mods,
    /// then local mods, then Workshop items, each by folder name.
    private static func skyveOrder(_ a: Package, _ b: Package) -> Bool {
        func rank(_ source: PackageSource) -> Int {
            switch source {
            case .gameMods: 0
            case .localMods, .localAssets: 1
            case .workshop: 2
            }
        }
        return (rank(a.source), a.folder.lastPathComponent) < (rank(b.source), b.folder.lastPathComponent)
    }

    /// The `LoadOrder` in `ModConfig.xml`, or `nil` when the file has no entry, which isn't
    /// "loads last".
    private func recordedOrder(_ package: Package) -> Int? {
        files.namesMod(at: package.gamePath) ? package.modState?.loadOrder : nil
    }
}
