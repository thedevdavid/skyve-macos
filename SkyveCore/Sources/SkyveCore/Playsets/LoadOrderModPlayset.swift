import Foundation

/// A playset of the old Load Order Mod, `LoadOrder/LOMPlaysets/<name>.xml` in the **Game data
/// folder**, as its `LoadOrderProfile` class is written by .NET's `XmlSerializer`, and the
/// **Playset** Skyve converts it into.
///
/// Like `XmlSerializer`, elements may come in any order, unknown ones are ignored, and a
/// missing one takes the class's default: `LoadEnabled` and `LoadUsed` on, every other flag
/// off. A DLC name the enum doesn't have fails the whole file, as it fails Skyve's reader.
struct LoadOrderModPlayset {
    struct Mod {
        var includedPath: String?
        var isEnabled: Bool
        var isIncluded: Bool
    }

    struct Asset {
        var includedPath: String?
        var isIncluded: Bool
    }

    struct ReadError: Error, CustomStringConvertible {
        var description: String
    }

    var mods: [Mod]
    var assets: [Asset]
    var excludedDLCs: [UInt32]
    var skipFilePath: String?
    var loadEnabled: Bool
    var loadUsed: Bool

    init(_ data: Data) throws(ReadError) {
        let root: SerializedXML
        do {
            root = try SerializedXML(document: data)
        } catch {
            throw ReadError(description: "it isn't readable XML: \(error)")
        }
        guard root.name == "LoadOrderProfile" else { throw ReadError(description: "it isn't a Load Order Mod playset") }
        mods = try (root.child(named: "Mods")?.children(named: "Mod") ?? []).map { (mod) throws(ReadError) in
            Mod(includedPath: mod.child(named: "IncludedPath")?.text, isEnabled: try Self.flag(mod, "IsEnabled", default: false), isIncluded: try Self.flag(mod, "IsIncluded", default: false))
        }
        assets = try (root.child(named: "Assets")?.children(named: "Asset") ?? []).map { (asset) throws(ReadError) in
            Asset(includedPath: asset.child(named: "IncludedPath")?.text, isIncluded: try Self.flag(asset, "IsIncluded", default: false))
        }
        // Skyve reads the Workshop id of every included entry's path, and fails on one with none.
        if mods.contains(where: { $0.isIncluded && $0.includedPath == nil }) || assets.contains(where: { $0.isIncluded && $0.includedPath == nil }) {
            throw ReadError(description: "an included mod or asset has no path")
        }
        excludedDLCs = try (root.child(named: "ExcludedDLCs")?.children(named: "DLC") ?? []).map { (dlc) throws(ReadError) in
            guard let id = Self.dlcIDs[dlc.text.trimmingCharacters(in: .whitespacesAndNewlines)] else {
                throw ReadError(description: "it names a DLC Skyve doesn't know, \(dlc.text)")
            }
            return id
        }
        skipFilePath = root.child(named: "SkipFilePath")?.text
        loadEnabled = try Self.flag(root, "LoadEnabled", default: true)
        loadUsed = try Self.flag(root, "LoadUsed", default: true)
    }

    /// The **Playset** Skyve makes of it, named `name` and last used `lastUsed`: the included
    /// mods and assets in the file's order, each Workshop id read from its path, with
    /// `AutoSave` off. Paths keep their tokens; their separators become `/`, as the game on a
    /// Mac names them. The skip file is used when `skipFileExists` finds its stored path.
    func playset(named name: String, lastUsed: String, tokens: PathTokens, skipFileExists: (String) -> Bool) -> PlaysetDocument {
        /// The path with Skyve's tokens, round-tripped as Skyve does, with `/` separators.
        func relative(_ path: String) -> String {
            tokens.relativePath(tokens.localPath(path)).replacing("\\", with: "/")
        }
        let mods = self.mods.filter(\.isIncluded).map { mod in
            let path = relative(mod.includedPath ?? "")
            return PlaysetDocument.modEntry(relativePath: path, workshopID: Self.workshopID(in: path), isEnabled: mod.isEnabled)
        }
        let assets = self.assets.filter(\.isIncluded).map { asset in
            let path = relative(asset.includedPath ?? "")
            return PlaysetDocument.assetEntry(relativePath: path, workshopID: Self.workshopID(in: path))
        }
        let skipFile = skipFilePath.map(tokens.localPath)
        return .new(
            name: name,
            lastUsed: lastUsed,
            mods: mods,
            assets: assets,
            excludedDLCs: excludedDLCs,
            loadingScreenMod: LoadingScreenModSettings(loadEnabled: loadEnabled, loadUsed: loadUsed, skipFile: skipFile, useSkipFile: skipFilePath.map(skipFileExists) ?? false),
            autoSave: false
        )
    }

    /// The id after `%WORKSHOP%/` (8 to 20 digits), as Skyve reads it; `nil` for none.
    static func workshopID(in path: String) -> UInt64? {
        guard let match = path.firstMatch(of: /%WORKSHOP%[\\\/](\d{8,20})/) else { return nil }
        return UInt64(match.1)
    }

    /// Load Order Mod's `DLC` enum, by the names `XmlSerializer` writes.
    private static let dlcIDs: [String: UInt32] = [
        "None": 0,
        "DeluxeDLC": 346791,
        "AfterDarkDLC": 369150,
        "SnowFallDLC": 420610,
        "Football": 456200,
        "NaturalDisastersDLC": 515191,
        "ModderPack1": 515190,
        "MusicDLCs": 547501,
        "InMotionDLC": 547502,
        "ModderPack2": 547500,
        "OrientalBuildings": 563850,
        "GreenCitiesDLC": 614580,
        "MusicFestival": 614581,
        "ParksDLC": 715191,
        "IndustryDLC": 715194,
        "Christmas": 715192,
        "ModderPack3": 715190,
        "CampusDLC": 944071,
        "ModderPack4": 1059820,
        "UrbanDLC": 1146930,
        "ModderPack5": 1148020,
        "ModderPack6": 1148022,
        "ModderPack7": 1531470,
        "ModderPack8": 1531471,
        "AirportDLC": 1726380,
        "ModderPack9": 1726382,
        "ModderPack10": 1726381,
        "ModderPack11": 1992290,
        "ModderPack12": 1992291,
        "PlazasAndPromenadesDLC": 2008400,
        "ModderPack13": 2144481,
        "ModderPack14": 2144480,
        "FinancialDistrictsDLC": 2148901,
        "ModderPack15": 2148903,
    ]

    /// A flag as .NET's `XmlConvert` reads one: `true`, `false`, `1` or `0`, anything else
    /// failing the file.
    private static func flag(_ element: SerializedXML, _ name: String, default value: Bool) throws(ReadError) -> Bool {
        guard let child = element.child(named: name) else { return value }
        switch child.text.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "true", "1": return true
        case "false", "0": return false
        default: throw ReadError(description: "\(name) isn't true or false")
        }
    }
}
