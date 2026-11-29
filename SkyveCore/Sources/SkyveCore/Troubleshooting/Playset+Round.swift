/// How a **Troubleshooting session** round changes the playset it applies, in memory only:
/// the playset file never changes.
extension Playset {
    /// Leaves out the entries of some installed mods and assets, and adds entries for others,
    /// all named by their game paths compared ignoring case. Every entry that resolves to a
    /// left-out one is left out, duplicates included. An added mod is **Enabled**; an added
    /// path the playset already has, or that no installed mod or asset has, changes nothing.
    mutating func adjust(leavingOut leftOut: Set<String>, addingIn added: Set<String>, library: Library, game: PathTokens) {
        if !leftOut.isEmpty {
            let keys = Set(leftOut.map { $0.lowercased() })
            mods.removeAll { entry in
                entry.package.flatMap(library.package).map { keys.contains($0.gamePath.lowercased()) } ?? false
            }
            assets.removeAll { keys.contains(game.localPath($0.relativePath).lowercased()) }
        }
        guard !added.isEmpty else { return }
        let keys = Set(added.map { $0.lowercased() })
        let modsInPlayset = Set(mods.compactMap(\.package))
        let assetsInPlayset = Set(assets.map { game.localPath($0.relativePath).lowercased() })
        for package in library.packages {
            if package.mod != nil, keys.contains(package.gamePath.lowercased()), !modsInPlayset.contains(package.id) {
                mods.append(PlaysetMod(
                    relativePath: game.relativePath(package.gamePath), localPath: package.gamePath,
                    workshopID: package.id.workshopID?.rawValue, isEnabled: true, package: package.id))
            }
            for asset in package.assets where keys.contains(asset.gamePath.lowercased()) && !assetsInPlayset.contains(asset.gamePath.lowercased()) {
                assets.append(PlaysetAsset(
                    relativePath: game.relativePath(asset.gamePath), localPath: asset.gamePath,
                    workshopID: package.id.workshopID?.rawValue, package: package.id, gamePath: asset.gamePath))
            }
        }
    }
}
