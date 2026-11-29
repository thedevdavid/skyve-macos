/// The installed **Packages** and **Assets** by the path the game names them by, compared as
/// Skyve looks up a playset entry: the exact string, ignoring case. A doubled separator never
/// matches.
struct LibraryIndex {
    private var packages: [String: Package] = [:]
    private var assets: [String: IndexedAsset] = [:]

    init(_ library: Library) {
        for package in library.packages {
            packages[Self.key(package.gamePath)] = package
            for asset in package.assets {
                assets[Self.key(asset.gamePath)] = IndexedAsset(asset: asset, package: package.id)
            }
        }
    }

    func package(at gamePath: String) -> Package? {
        packages[Self.key(gamePath)]
    }

    func asset(at gamePath: String) -> IndexedAsset? {
        assets[Self.key(gamePath)]
    }

    private static func key(_ path: String) -> String {
        path.lowercased()
    }
}

/// An installed **Asset** with the **Package** that holds it.
struct IndexedAsset {
    var asset: Asset
    var package: Package.ID
}
