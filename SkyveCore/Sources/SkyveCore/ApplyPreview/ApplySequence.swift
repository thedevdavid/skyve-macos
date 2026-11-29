import Foundation

/// Skyve's apply sequence for one **Playset**, run in memory over the parsed **Game-side
/// files**. It produces each file's entry changes and bytes and never writes.
///
/// Every rule is a no-op on files Skyve wrote for the same playset, so an apply that changes
/// nothing rewrites nothing:
/// - existing entries are edited in place and new ones appended, keeping file order;
/// - an **Included** mod with no `ModConfig.xml` entry gets none, since a missing entry
///   already means included;
/// - a disabled mod with no `.enabled` flag gets none, since a missing flag already reads
///   as disabled, unless the apply excludes it: Skyve disables a mod as it excludes it, which
///   writes the flag;
/// - `AssetConfig.xml` keeps every exclusion the playset doesn't lift, **Phantom
///   exclusions** and assets that aren't installed included.
struct ApplySequence {
    var roots: Roots
    var library: Library
    var files: GameSideFiles
    var playset: Playset
    /// Skyve's simple mode: every **Included** mod is written **Enabled**, whatever its entry's
    /// stored flag, since the next launch would enable it anyway.
    var enabledFollowsIncluded = false

    func preview() -> ApplyPreview {
        let selection = Selection(library: library, playset: playset, game: PathTokens(roots.seenByGame), enabledFollowsIncluded: enabledFollowsIncluded)
        // A Game-side file that exists but can't be read is left out: rebuilding it from empty
        // would drop every entry the apply doesn't touch.
        let unreadable = Set(files.problems.map(\.file))
        var previews = [currentPlaysetPreview()] + [
            dlcConfigPreview(),
            modConfigPreview(selection),
            userGameStatePreview(selection),
            assetConfigPreview(selection),
        ].filter { preview in
            !unreadable.contains { preview.file == .gameSide($0) }
        }
        if let settings = loadingScreenModPreview() {
            previews.append(settings)
        }
        return ApplyPreview(
            playsetName: playset.name,
            files: previews,
            forcedRequiredMods: selection.forcedRequiredMods,
            missingMods: selection.missingMods,
            missingAssets: selection.missingAssets,
            unreadableFiles: files.problems
        )
    }

    // MARK: Files

    private func currentPlaysetPreview() -> FilePreview {
        let existing = contents(of: .currentPlayset)
        let new = Data(playset.name.utf8)
        let before = existing.map { String(decoding: $0, as: UTF8.self) }
        let changes = before == playset.name ? [] : [EntryChange(key: "CurrentPlayset", before: before, after: playset.name)]
        return FilePreview(file: .currentPlayset, changes: changes, write: FileWrite(existing: existing, new: new))
    }

    private func dlcConfigPreview() -> FilePreview {
        var config = files.dlcConfig ?? DlcConfig()
        let before = config.removedDLCs
        // The same DLCs in another order exclude the same DLCs, so the file keeps its order.
        if Set(before) != Set(playset.excludedDLCs) {
            config.removedDLCs = playset.excludedDLCs
        }
        let changes = before.filter { !playset.excludedDLCs.contains($0) }.map { EntryChange(key: String($0), before: "excluded", after: nil) }
            + playset.excludedDLCs.filter { !before.contains($0) }.map { EntryChange(key: String($0), before: nil, after: "excluded") }
        return preview(.dlcConfig, changes: changes, bytes: config.document)
    }

    private func modConfigPreview(_ selection: Selection) -> FilePreview {
        var config = files.modConfig ?? ModConfig()
        var changes: [EntryChange] = []
        var named: Set<String> = []
        for index in config.entries.indices {
            let key = GamePathComparison.key(config.entries[index].path)
            named.insert(key)
            guard let mod = selection.mod(withKey: key) else { continue }
            let excluded = !mod.isIncluded
            if config.entries[index].isExcluded != excluded {
                changes.append(EntryChange(key: config.entries[index].path, before: Self.inclusion(!config.entries[index].isExcluded), after: Self.inclusion(!excluded)))
                config.entries[index].isExcluded = excluded
            }
        }
        for mod in selection.mods where !mod.isIncluded && !named.contains(GamePathComparison.key(mod.gamePath)) {
            config.entries.append(ModConfig.Entry(isExcluded: true, loadOrder: 0, path: mod.gamePath))
            changes.append(EntryChange(key: mod.gamePath, before: nil, after: Self.inclusion(false)))
        }
        return preview(.modConfig, changes: changes, bytes: config.document)
    }

    private func userGameStatePreview(_ selection: Selection) -> FilePreview {
        var settings = files.settings ?? SettingsFile(version: 3)
        var changes: [EntryChange] = []
        for mod in selection.mods {
            let key = SettingsString(EnabledKey.forMod(at: mod.gamePath))
            if let index = settings.bools.firstIndex(where: { $0.key == key }) {
                guard settings.bools[index].value != mod.isEnabled else { continue }
                changes.append(EntryChange(key: mod.gamePath, before: Self.flag(settings.bools[index].value), after: Self.flag(mod.isEnabled)))
                settings.bools[index].value = mod.isEnabled
            } else if mod.isEnabled || (!mod.isIncluded && files.modState(at: mod.gamePath).isIncluded) {
                // Skyve disables a mod as it excludes it, which writes the flag.
                settings.bools.append(SettingsFile.Entry(key: key, value: mod.isEnabled))
                changes.append(EntryChange(key: mod.gamePath, before: "no flag", after: Self.flag(mod.isEnabled)))
            }
        }
        return preview(.userGameState, changes: changes, bytes: settings.bytes)
    }

    /// Skyve keeps the exclusions in a .NET `HashSet` loaded in file order, so a lifted
    /// exclusion frees its place and the next new one fills the place freed last; once none is
    /// free, new ones are appended. It walks the installed assets in its own order. Every
    /// exclusion it doesn't lift stays, **Phantom exclusions** and assets that aren't installed
    /// included.
    private func assetConfigPreview(_ selection: Selection) -> FilePreview {
        let existing = files.assetConfig ?? AssetConfig()
        var slots: [String?] = existing.excludedAssets
        var slotsByKey: [String: [Int]] = [:]
        for (index, path) in existing.excludedAssets.enumerated() {
            slotsByKey[GamePathComparison.key(path), default: []].append(index)
        }
        var freed: [Int] = []
        var changes: [EntryChange] = []
        for asset in selection.assets {
            let key = GamePathComparison.key(asset.gamePath)
            if asset.isIncluded {
                for index in slotsByKey.removeValue(forKey: key) ?? [] {
                    changes.append(EntryChange(key: slots[index] ?? "", before: "excluded", after: nil))
                    slots[index] = nil
                    freed.append(index)
                }
            } else if slotsByKey[key] == nil {
                let entry = asset.gamePath.lowercased()
                let index = freed.popLast() ?? slots.count
                if index == slots.count { slots.append(entry) } else { slots[index] = entry }
                slotsByKey[key] = [index]
                changes.append(EntryChange(key: entry, before: nil, after: "excluded"))
            }
        }
        guard !changes.isEmpty else {
            return preview(.assetConfig, changes: [], bytes: existing.document)
        }
        return preview(.assetConfig, changes: changes, bytes: AssetConfig(excludedAssets: slots.compactMap(\.self)).document)
    }

    private func loadingScreenModPreview() -> FilePreview? {
        guard let settings = playset.loadingScreenModSettings,
            let existing = contents(of: .loadingScreenModSettings),
            var file = LoadingScreenModFile(data: existing)
        else { return nil }
        let changes = file.copy(settings)
        return FilePreview(file: .loadingScreenModSettings, changes: changes, write: changes.isEmpty ? .unchanged : FileWrite(existing: existing, new: file.data))
    }

    // MARK: Helpers

    private func preview(_ file: GameSideFile, changes: [EntryChange], bytes: Data) -> FilePreview {
        FilePreview(file: .gameSide(file), changes: changes, write: FileWrite(existing: contents(of: .gameSide(file)), new: bytes))
    }

    private func contents(of file: PreviewedFile) -> Data? {
        try? Data(contentsOf: roots.gameData.appending(path: file.relativePath))
    }

    private static func inclusion(_ isIncluded: Bool) -> String { isIncluded ? "included" : "excluded" }
    private static func flag(_ isEnabled: Bool) -> String { isEnabled ? "enabled" : "disabled" }
}

/// What the playset selects among the installed **Packages**: every installed **Mod** with the
/// state the apply gives it, and which installed **Assets** it includes.
private struct Selection {
    struct SelectedMod {
        var gamePath: String
        var dllNames: Set<String>
        var isIncluded = false
        var isEnabled = false
    }

    private(set) var mods: [SelectedMod] = []
    private(set) var forcedRequiredMods: [String] = []
    private(set) var missingMods: [PlaysetMod] = []
    private(set) var missingAssets: [PlaysetAsset] = []
    /// Every installed **Asset**, in Skyve's order, with whether the playset includes it.
    private(set) var assets: [(gamePath: String, isIncluded: Bool)] = []
    private var modsByKey: [String: Int] = [:]
    private var modsByID: [Package.ID: Int] = [:]

    init(library: Library, playset: Playset, game: PathTokens, enabledFollowsIncluded: Bool) {
        let packages = GamePathComparison.sortedInSkyveOrder(library.packages, by: \.gamePath)
        for package in packages {
            guard let mod = package.mod else { continue }
            modsByKey[GamePathComparison.key(package.gamePath)] = mods.count
            modsByID[package.id] = mods.count
            mods.append(SelectedMod(
                gamePath: package.gamePath,
                dllNames: Set(mod.dlls.map { $0.relativePath.split(separator: "/").last.map(String.init)?.lowercased() ?? "" })
            ))
        }

        // Each entry already names the installed package its path resolves to, matched as
        // Skyve looks a playset entry up: the exact path, ignoring case only.
        for entry in playset.mods {
            if let package = entry.package, let slot = modsByID[package] {
                mods[slot].isIncluded = true
                mods[slot].isEnabled = enabledFollowsIncluded || entry.isEnabled
            } else {
                missingMods.append(entry)
            }
        }
        forceRequiredMods()

        var includedKeys: Set<String> = []
        for entry in playset.assets {
            if entry.isMissing {
                missingAssets.append(entry)
            } else {
                includedKeys.insert(GamePathComparison.key(game.localPath(entry.relativePath)))
            }
        }
        assets = GamePathComparison.sortedInSkyveOrder(packages.flatMap(\.assets).map(\.gamePath)) { $0 }
            .map { ($0, includedKeys.contains(GamePathComparison.key($0))) }
    }

    func mod(withKey key: String) -> SelectedMod? {
        modsByKey[key].map { mods[$0] }
    }

    /// For each kind of **Required mod**, when no mod of that kind ends up **Included** and
    /// **Enabled**, every mod of that kind is forced on. As in Skyve, one mod of each kind is
    /// enough: a second copy the playset leaves out stays off.
    private mutating func forceRequiredMods() {
        for dll in LibraryScan.requiredDLLs.sorted() {
            let kind = mods.indices.filter { mods[$0].dllNames.contains(dll) }
            guard !kind.contains(where: { mods[$0].isIncluded && mods[$0].isEnabled }) else { continue }
            for index in kind {
                mods[index].isIncluded = true
                mods[index].isEnabled = true
                forcedRequiredMods.append(mods[index].gamePath)
            }
        }
    }
}
