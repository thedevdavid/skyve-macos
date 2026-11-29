import SkyveCore

/// A **Playset**'s mods and assets as the contents tab lists them. An entry is named after the
/// installed **Package** it resolves to, Workshop or local; a missing one by the last part of
/// its stored path.
nonisolated struct PlaysetContents: Equatable {
    struct ModEntry: Identifiable, Equatable {
        /// The stored path for a playset entry, the game path for an installed mod it leaves out.
        let id: String
        let name: String
        /// The installed package the entry resolves to.
        let package: Package.ID?
        /// The playset has an entry for it.
        let isIncluded: Bool
        /// No installed package has the entry's path.
        let isMissing: Bool
        let isEnabled: Bool
        let workshopID: UInt64?

        var path: String { id }
        var includedSortKey: Int { isIncluded ? 0 : 1 }
        var enabledSortKey: Int { isEnabled ? 0 : 1 }
        var workshopSortKey: UInt64 { workshopID ?? 0 }

        /// The one edit the Included toggle makes: an entry is removed by its stored path, as
        /// Skyve does; an installed mod left out is added, also **Enabled** when the two aren't
        /// kept apart.
        func includedEdit(keepingEnabledApart: Bool) -> PlaysetEdit? {
            if isIncluded { return .removeEntry(relativePath: id) }
            return package.map { keepingEnabledApart ? .setModIncluded($0, true) : .setModEnabled($0, true) }
        }
    }

    struct AssetEntry: Identifiable, Equatable {
        /// The stored path for a playset entry, the game path for an installed asset it leaves out.
        let id: String
        let name: String
        let packageName: String
        let isIncluded: Bool
        let isMissing: Bool
        let workshopID: UInt64?

        var path: String { id }
        var includedSortKey: Int { isIncluded ? 0 : 1 }
        var workshopSortKey: UInt64 { workshopID ?? 0 }

        var includedEdit: PlaysetEdit {
            isIncluded ? .removeEntry(relativePath: id) : .setAssetIncluded(gamePath: id, true)
        }
    }

    let mods: [ModEntry]
    let assets: [AssetEntry]

    init(_ playset: Playset, in library: Library) {
        mods = playset.mods.map { mod in
            let package = mod.package.flatMap(library.package)
            return ModEntry(
                id: mod.relativePath,
                name: package?.displayName ?? Self.lastComponent(of: mod.relativePath),
                package: mod.package,
                isIncluded: true,
                isMissing: mod.isMissing,
                isEnabled: mod.isEnabled,
                workshopID: mod.workshopID
            )
        }
        assets = playset.assets.map { asset in
            let package = asset.package.flatMap(library.package)
            return AssetEntry(
                id: asset.relativePath,
                name: Self.lastComponent(of: asset.relativePath),
                packageName: package?.displayName ?? "",
                isIncluded: true,
                isMissing: asset.isMissing,
                workshopID: asset.workshopID
            )
        }
    }

    /// The playset's entries, then every installed **Mod** and **Asset** it leaves out, as the
    /// core lists them, so the contents tab can include them. Built only for the playset on screen.
    func withInstalledLeftOut(of playset: Playset, in library: Library) -> PlaysetContents {
        let leftOut = playset.leftOut(of: library)
        let leftOutMods = leftOut.mods.compactMap(library.package).map { package in
            ModEntry(id: package.gamePath, name: package.displayName, package: package.id, isIncluded: false,
                     isMissing: false, isEnabled: false, workshopID: package.workshopID?.rawValue)
        }
        let leftOutAssets = leftOut.assets.map { item in
            let package = library.package(item.package)
            return AssetEntry(id: item.asset.gamePath, name: item.asset.name, packageName: package?.displayName ?? "",
                              isIncluded: false, isMissing: false, workshopID: package?.workshopID?.rawValue)
        }
        return PlaysetContents(mods: mods + leftOutMods, assets: assets + leftOutAssets)
    }

    private init(mods: [ModEntry], assets: [AssetEntry]) {
        self.mods = mods
        self.assets = assets
    }

    /// The last part of a stored path, for display only, without a `.crp` extension.
    private static func lastComponent(of path: String) -> String {
        let last = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        return last.hasSuffix(".crp") ? String(last.dropLast(4)) : last
    }
}
