import Foundation

/// How a **Troubleshooting session** picks its suspects and halves them, after Skyve's
/// troubleshooting, read for behaviour only.
enum SuspectHalving {
    /// The suspects of a kind, in playset order, or library order for items the playset
    /// leaves out. **Required mods** and the mods the snapshot marks as standard are never
    /// suspects, nor are the assets of a standard package. Included mods that need each other
    /// form one group; items the playset leaves out are never grouped, as in Skyve.
    static func suspects(
        _ kind: TroubleshootingKind,
        cause: TroubleshootingCause,
        in playset: Playset,
        library: Library,
        game: PathTokens,
        requirements: ModRequirements,
        recentSince: Date
    ) -> [[TroubleshootingItem]] {
        let isStandard = { (id: Package.ID) in id.workshopID.map(requirements.isStandardMod) ?? false }
        let isSuspectMod = { (package: Package) in package.mod != nil && !package.isRequired && !isStandard(package.id) }
        switch (kind, cause) {
        case (.mods, .includedItem), (.mods, .recentItem):
            var seen: Set<Package.ID> = []
            var mods: [(item: TroubleshootingItem, id: WorkshopID?)] = []
            for entry in playset.mods {
                guard let id = entry.package, let package = library.package(id), isSuspectMod(package),
                      cause != .recentItem || ChangeDates.newest(in: package.folder).map({ $0 > recentSince }) == true,
                      seen.insert(id).inserted
                else { continue }
                let item = TroubleshootingItem(relativePath: entry.relativePath, name: package.mod?.name ?? package.folder.lastPathComponent, gamePath: package.gamePath)
                mods.append((item, id.workshopID))
            }
            return paired(mods, requirements: requirements)
        case (.assets, .includedItem), (.assets, .recentItem):
            let index = LibraryIndex(library)
            var seen: Set<String> = []
            return playset.assets.compactMap { entry in
                guard let indexed = index.asset(at: game.localPath(entry.relativePath)), !isStandard(indexed.package),
                      case let asset = indexed.asset,
                      cause != .recentItem || ChangeDates.newest(in: URL(filePath: asset.path)).map({ $0 > recentSince }) == true,
                      seen.insert(asset.gamePath.lowercased()).inserted
                else { return nil }
                return [TroubleshootingItem(relativePath: entry.relativePath, name: asset.name, gamePath: asset.gamePath)]
            }
        case (.mods, .leftOutItem):
            return playset.leftOut(of: library).mods.compactMap { id in
                guard let package = library.package(id), isSuspectMod(package) else { return nil }
                return [TroubleshootingItem(relativePath: game.relativePath(package.gamePath), name: package.mod?.name ?? package.folder.lastPathComponent, gamePath: package.gamePath)]
            }
        case (.assets, .leftOutItem):
            return playset.leftOut(of: library).assets.filter { !isStandard($0.package) }.map { leftOut in
                [TroubleshootingItem(relativePath: game.relativePath(leftOut.asset.gamePath), name: leftOut.asset.name, gamePath: leftOut.asset.gamePath)]
            }
        }
    }

    /// Moves `session` on to its next round over the suspects that remain: it keeps half of
    /// them and leaves the rest out, or for ``TroubleshootingCause/leftOutItem`` adds half of
    /// them. A single group left is what is at fault, and the last round applies that finding. Unlike Skyve, a
    /// group is never split, so no round tests a mod without one it needs.
    static func nextRound(_ session: inout TroubleshootingSession, from remaining: [[TroubleshootingItem]]) {
        session.suspects = remaining
        let (tested, untested): ([[TroubleshootingItem]], [[TroubleshootingItem]])
        if remaining.count > 1 {
            (tested, untested) = halves(remaining)
            session.round += 1
        } else {
            // The finding: what was at fault leaves the playset, or what was lacking joins it.
            let found = remaining.first ?? []
            session.found = found
            (tested, untested) = session.cause.addsSuspects ? ([found], []) : ([], [found])
        }
        session.underTest = tested
        session.stage = .waitingForLaunch
        if session.cause.addsSuspects {
            session.added = tested.flatMap { $0 }
        } else {
            session.leftOut = untested.flatMap { $0 }
        }
    }

    /// The most rounds the session can take to narrow `suspects` down to one.
    static func mostRounds(_ suspects: [[TroubleshootingItem]]) -> Int {
        guard suspects.count > 1 else { return 0 }
        let (kept, left) = halves(suspects)
        return 1 + max(mostRounds(kept), mostRounds(left))
    }

    /// Splits the groups into two halves of about the same number of items, the largest group
    /// first, as Skyve does.
    private static func halves(_ groups: [[TroubleshootingItem]]) -> (kept: [[TroubleshootingItem]], left: [[TroubleshootingItem]]) {
        var kept: [[TroubleshootingItem]] = []
        var left: [[TroubleshootingItem]] = []
        var keptCount = 0
        var leftCount = 0
        let largestFirst = groups.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map(\.element)
        for group in largestFirst {
            if keptCount > leftCount {
                left.append(group)
                leftCount += group.count
            } else {
                kept.append(group)
                keptCount += group.count
            }
        }
        return (kept, left)
    }

    /// Groups each mod with the mods it needs, by the **Compatibility snapshot** and counting
    /// stand-ins (``ModRequirements/standIns(for:)``), keeping the order of each group's first
    /// mod.
    private static func paired(_ mods: [(item: TroubleshootingItem, id: WorkshopID?)], requirements: ModRequirements) -> [[TroubleshootingItem]] {
        var group = Array(mods.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while group[index] != index { index = group[index] }
            return index
        }
        var slots: [WorkshopID: Int] = [:]
        for (slot, mod) in mods.enumerated() {
            if let id = mod.id { slots[id] = slot }
        }
        for (slot, mod) in mods.enumerated() {
            guard let id = mod.id else { continue }
            for required in requirements.required(by: id) {
                for other in requirements.standIns(for: required).compactMap({ slots[$0] }) where other != slot {
                    group[root(other)] = root(slot)
                }
            }
        }
        var order: [Int] = []
        var members: [Int: [TroubleshootingItem]] = [:]
        for (slot, mod) in mods.enumerated() {
            let key = root(slot)
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(mod.item)
        }
        return order.compactMap { members[$0] }
    }
}

/// When an item last changed, as Skyve dates it: the newest modification date of any file in
/// a package's folder, or of the asset's own file. Finder's `.DS_Store` is skipped, so opening
/// a folder in Finder doesn't make it recent.
enum ChangeDates {
    static func newest(in url: URL) -> Date? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        if values.isRegularFile == true { return values.contentModificationDate }
        var newest: Date?
        let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let file = files?.nextObject() as? URL {
            guard file.lastPathComponent != ".DS_Store",
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let date = values.contentModificationDate
            else { continue }
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        return newest
    }
}
