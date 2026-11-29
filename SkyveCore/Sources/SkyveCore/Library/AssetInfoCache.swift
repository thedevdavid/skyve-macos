import Foundation

/// The asset names the **Companion mod** caches in the **Skyve folder**'s `AssetInfoCache.xml`.
///
/// Entries are matched on their path inside a package source (the Workshop folder, `Addons`,
/// the game's `Files`), so a cache written for one home folder still names the assets of a
/// copy elsewhere. Matching ignores case and treats `\` and `/` as equal, as the game does.
/// A doubled separator is kept, so such an entry never matches.
struct AssetInfoCache: Sendable {
    /// The file's name in the **Skyve folder**.
    static let fileName = "AssetInfoCache.xml"

    private var names: [SourceKey: String] = [:]

    init(contentsOf url: URL) {
        guard let document = try? XMLDocument(contentsOf: url) else { return }
        let assets = (try? document.nodes(forXPath: "/AssetInfoCache/Assets/Asset")) ?? []
        for case let asset as XMLElement in assets {
            guard
                let path = asset.elements(forName: "Path").first?.stringValue,
                let name = asset.elements(forName: "Name").first?.stringValue, !name.isEmpty,
                let key = SourceKey(path: path)
            else { continue }
            names[key] = name
        }
    }

    func name(source: PackageSource, relativePath: String) -> String? {
        names[SourceKey(source: source, relativePath: relativePath)]
    }
}

/// A file's place inside a package source, compared the way the game compares paths.
struct SourceKey: Hashable, Sendable {
    var source: PackageSource
    var relativePath: String

    init(source: PackageSource, relativePath: String) {
        self.source = source
        self.relativePath = relativePath.replacingOccurrences(of: "\\", with: "/").lowercased()
    }

    /// The source and inner path of an absolute path written by the game; `nil` outside every source.
    init?(path: String) {
        let path = path.replacingOccurrences(of: "\\", with: "/")
        let markers: [(String, PackageSource)] = [
            ("/\(SteamLibraries.workshopPath)/", .workshop),
            ("/Addons/Mods/", .localMods),
            ("/Addons/Assets/", .localAssets),
            ("/Files/Mods/", .gameMods),
        ]
        for (marker, source) in markers {
            if let range = path.range(of: marker, options: [.caseInsensitive, .backwards]) {
                self.init(source: source, relativePath: String(path[range.upperBound...]))
                return
            }
        }
        return nil
    }
}
