import Foundation

/// The **Playsets** in the **Skyve folder** and the **Current playset**.
public struct Playsets: Sendable, Equatable {
    /// Every readable playset in `Profiles/`, sorted by name.
    public var playsets: [Playset]
    /// The name in the **Skyve folder**'s `CurrentPlayset` file, or `nil` when it is missing or empty.
    public var currentPlaysetName: String?
    /// Things the player should know, such as Wine Skyve opening a different playset.
    public var notices: [PlaysetNotice]
    /// Files that couldn't be read. The other playsets are still listed.
    public var problems: [PlaysetProblem]

    /// The **Current playset**, when a playset file has its name.
    public var current: Playset? { playsets.first(where: \.isCurrent) }

    /// The playsets with an entry that resolves to this installed **Package**, by name.
    public func containing(_ package: Package.ID) -> [Playset] {
        playsets.filter { $0.contains(package) }
    }
}

/// One **Playset**, read from `Profiles/<name>.json`.
public struct Playset: Sendable, Equatable, Identifiable {
    /// The file name without `.json`, which Skyve uses as the playset's name.
    public var name: String
    public var file: URL
    /// Whether this is the **Current playset**.
    public var isCurrent: Bool
    /// Skyve's unsaved temporary playset. Skyve deletes such files when it next starts.
    public var isTemporary: Bool
    /// When the playset was last applied. For a playset never used, the file's modification
    /// date, as Skyve shows it.
    public var lastUsed: Date
    /// When the playset file was last written, which Skyve shows as its last edit.
    public var lastEdited: Date
    /// When the playset file was created.
    public var created: Date
    /// The **Mods** the playset includes. Every listed mod is **Included**.
    public var mods: [PlaysetMod]
    /// The **Assets** the playset includes. Every listed asset is **Included**.
    public var assets: [PlaysetAsset]
    /// The app ids of the DLCs the playset excludes.
    public var excludedDLCs: [UInt32]
    public var launchOptions: LaunchOptions
    /// The Loading Screen Mod settings an **Apply** copies, or `nil` when the playset has none.
    public var loadingScreenModSettings: LoadingScreenModSettings?
    /// Whether re-serialising the playset reproduces its file byte for byte.
    public var roundTrip: PlaysetRoundTrip
    /// Marked as a favourite in Skyve.
    public var isFavorite: Bool
    /// The colour Skyve shows the playset in, or `nil` for none or one this app can't read.
    public var color: PlaysetColor?
    /// What the playset is for, as Skyve's playset settings pick it.
    public var usage: PlaysetUsage

    public var id: String { name }
    public var modCount: Int { mods.count }
    public var assetCount: Int { assets.count }

    /// The installed **Mods** and **Assets** the playset has no entry for, so it leaves them
    /// out: what an **Apply** of it excludes.
    public func leftOut(of library: Library) -> PlaysetLeftOut {
        let mods = Set(self.mods.compactMap(\.package))
        let assets = Set(self.assets.compactMap { $0.gamePath?.lowercased() })
        return PlaysetLeftOut(
            mods: library.packages.filter { $0.mod != nil && !mods.contains($0.id) }.map(\.id),
            assets: library.packages.flatMap { package in
                package.assets.filter { !assets.contains($0.gamePath.lowercased()) }.map { PlaysetLeftOut.LeftOutAsset(package: package.id, asset: $0) }
            }
        )
    }

    /// The **Workshop ids** of the missing entries whose package isn't installed at all, each
    /// once, in the playset's order: what subscribing could bring back. A `%WORKSHOP%//<id>`
    /// duplicate of an installed package, a missing asset of an installed package, and a
    /// local entry, which has no id, aren't among them.
    public func missingWorkshopIDs(in library: Library) -> [WorkshopID] {
        let stored: [UInt64] = mods.filter(\.isMissing).compactMap(\.workshopID) + assets.filter(\.isMissing).compactMap(\.workshopID)
        var seen = Set<WorkshopID>()
        var ids: [WorkshopID] = []
        for id in stored.map({ WorkshopID($0) }) where library.package(.workshop(id)) == nil && seen.insert(id).inserted {
            ids.append(id)
        }
        return ids
    }

    /// How many missing entries are local, with no Workshop id to subscribe to.
    public var missingLocalEntryCount: Int {
        mods.count { $0.isMissing && $0.workshopID == nil } + assets.count { $0.isMissing && $0.workshopID == nil }
    }

    /// How much of an installed **Package** the playset includes: its **Mod** and every
    /// **Asset** (``PackageInclusion/whole``), some of them, or none of them, as Skyve ticks a playset
    /// in its include-in-another-playset list.
    public func inclusion(of package: Package) -> PackageInclusion {
        let includedAssets = Set(assets.compactMap { $0.gamePath?.lowercased() })
        var parts = package.assets.map { includedAssets.contains($0.gamePath.lowercased()) }
        if package.mod != nil { parts.append(mods.contains { $0.package == package.id }) }
        if !parts.contains(true) { return .absent }
        return parts.contains(false) ? .partly : .whole
    }

    /// Whether one of the playset's mod or asset entries resolves to this installed **Package**.
    func contains(_ package: Package.ID) -> Bool {
        mods.contains { $0.package == package } || assets.contains { $0.package == package }
    }
}

/// How much of a **Package** a **Playset** includes.
public enum PackageInclusion: Sendable, Hashable {
    /// The **Mod**, when there is one, and every **Asset**.
    case whole
    /// Some of them.
    case partly
    /// None of them.
    case absent
}

/// A **Mod** entry in a **Playset**.
public struct PlaysetMod: Sendable, Equatable {
    /// The path as stored, with Skyve's `%WORKSHOP%`, `%CITIES%` or `%LOCALAPPDATA%` token.
    public var relativePath: String
    /// The path on this Mac: the tokens replaced by the roots, nothing else changed.
    public var localPath: String
    /// The **Workshop id**, or `nil` for a local or built-in mod.
    public var workshopID: UInt64?
    /// The stored **Enabled** state.
    public var isEnabled: Bool
    /// The installed **Package** whose path, as the game names it, is this entry's path with
    /// its token replaced, compared ignoring case. Local and built-in entries match the same
    /// way as Workshop ones. A `%WORKSHOP%//<id>` duplicate never matches.
    public var package: Package.ID?

    /// No installed **Package** has this path, so applying the playset can't load it.
    public var isMissing: Bool { package == nil }
}

/// An **Asset** entry in a **Playset**.
public struct PlaysetAsset: Sendable, Equatable {
    /// The `.crp` path as stored, with Skyve's path token.
    public var relativePath: String
    /// The path on this Mac: the tokens replaced by the roots, nothing else changed.
    public var localPath: String
    /// The **Workshop id** of the asset's **Package**, or `nil` for a local asset.
    public var workshopID: UInt64?
    /// The installed **Package** holding the **Asset** at this entry's path, matched as a mod
    /// entry is: the token replaced, case aside.
    public var package: Package.ID?
    /// The matched installed **Asset**'s game path (``Asset/gamePath``), or `nil` when missing.
    public var gamePath: String?

    /// No installed **Asset** has this path, so applying the playset can't load it.
    public var isMissing: Bool { package == nil }
}

/// The installed content a **Playset** leaves out.
public struct PlaysetLeftOut: Sendable, Equatable {
    public struct LeftOutAsset: Sendable, Equatable {
        public var package: Package.ID
        public var asset: Asset
    }

    /// The **Packages** whose **Mod** the playset has no entry for.
    public var mods: [Package.ID]
    /// The **Assets** the playset has no entry for.
    public var assets: [LeftOutAsset]
}

/// A playset's settings for Loading Screen Mod, which an **Apply** copies into
/// `LoadingScreenModRevisited.xml` when that file exists.
public struct LoadingScreenModSettings: Sendable, Equatable {
    public var loadEnabled: Bool
    public var loadUsed: Bool
    /// `nil` when the playset sets no skip file.
    public var skipFile: String?
    public var useSkipFile: Bool

    /// What Skyve's `LsmSettings` starts with, and what a playset with none reads as here.
    public static let skyveDefault = LoadingScreenModSettings(loadEnabled: true, loadUsed: true, skipFile: nil, useSkipFile: false)

    public init(loadEnabled: Bool, loadUsed: Bool, skipFile: String?, useSkipFile: Bool) {
        self.loadEnabled = loadEnabled
        self.loadUsed = loadUsed
        self.skipFile = skipFile
        self.useSkipFile = useSkipFile
    }
}

/// A playset's colour in Skyve, stored as .NET writes a `System.Drawing.Color`: `"199, 38, 38"`.
public struct PlaysetColor: Sendable, Hashable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads `"R, G, B"`, or `"A, R, G, B"` with its alpha dropped. A named colour reads as `nil`.
    init?(dotNetText text: String) {
        let parts = text.split(separator: ",").map { UInt8($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 || parts.count == 4, parts.allSatisfy({ $0 != nil }) else { return nil }
        let rgb = parts.suffix(3).compactMap { $0 }
        self.init(red: rgb[0], green: rgb[1], blue: rgb[2])
    }

    /// The colour as .NET's `ColorConverter` writes an opaque colour.
    var dotNetText: String { "\(red), \(green), \(blue)" }
}

/// What a playset is for: Skyve's `PackageUsage`, one value picked in its playset settings.
public struct PlaysetUsage: RawRepresentable, Sendable, Hashable {
    public var rawValue: Int32

    public init(rawValue: Int32) { self.rawValue = rawValue }

    /// No usage picked yet: what a new playset has.
    public static let notSet = PlaysetUsage(rawValue: 0)
    /// Any use, which Skyve stores as -1.
    public static let any = PlaysetUsage(rawValue: -1)
    public static let cityBuilding = PlaysetUsage(rawValue: 1 << 0)
    public static let assetCreation = PlaysetUsage(rawValue: 1 << 1)
    public static let mapCreation = PlaysetUsage(rawValue: 1 << 2)
    public static let scenarioMaking = PlaysetUsage(rawValue: 1 << 3)
    public static let themeMaking = PlaysetUsage(rawValue: 1 << 4)

    /// The values Skyve offers, in its order.
    public static let choices: [PlaysetUsage] = [.any, .cityBuilding, .assetCreation, .mapCreation, .scenarioMaking, .themeMaking]
}

/// A playset's launch options, as Skyve's launcher stores them.
public struct LaunchOptions: Sendable, Equatable {
    public var useCitiesExe = false
    public var debugMono = false
    public var unityProfiler = false
    public var noWorkshop = false
    public var resetAssets = false
    public var noAssets = false
    public var noMods = false
    /// Left-hand traffic.
    public var leftHandTraffic = false
    public var developerUI = false
    public var newAsset = false
    public var loadAsset = false
    public var startNewGame = false
    public var loadSaveGame = false
    public var saveToLoad: String?
    public var mapToLoad: String?
    public var customArguments = ""

    public init() {}
}

/// The result of re-serialising a playset in memory, as a later writer would.
public enum PlaysetRoundTrip: Sendable, Equatable {
    /// The bytes match the file exactly.
    case identical
    /// The first byte that would change, such as where a file edited outside Skyve has a
    /// different line ending.
    case differs(atByteOffset: Int)
}

public enum PlaysetNotice: Sendable, Hashable {
    /// Wine Skyve's own saved current playset, in a CrossOver bottle, is not the
    /// **Current playset**, so Skyve would open a different one.
    case wineSkyveCurrentPlaysetDiffers(bottle: String, wineSkyvePlayset: String?, currentPlayset: String?)
}

/// A playset or Wine Skyve file that couldn't be read.
public struct PlaysetProblem: Sendable, Equatable {
    public var file: URL
    public var message: String
}

extension Core {
    /// The path the game names `file` by, as a playset stores Loading Screen Mod's skip file.
    public func gamePath(ofSkipFile file: URL) -> String {
        PathTokens(roots.seenByGame).localPath(PathTokens(roots: roots).relativePath(GamePaths.path(of: file)))
    }

    public func playsets() async -> Playsets {
        PlaysetsReader(roots: roots, library: LibraryIndex(LibraryScan(roots: roots).library())).read()
    }
}
