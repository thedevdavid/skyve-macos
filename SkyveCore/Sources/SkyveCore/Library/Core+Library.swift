import Foundation

/// The installed **Packages**, each with its **Mods** and **Assets** and the **Included** and
/// **Enabled** state the **Game-side files** give them.
public struct Library: Sendable, Equatable {
    /// Workshop packages by Workshop id, then local mods, the game's own mods and local assets,
    /// each by folder name.
    public var packages: [Package]
    /// Steam's app-wide Workshop state, or `nil` when its Workshop record could not be read.
    public var workshopRecord: WorkshopRecordState?
    /// The `AssetConfig.xml` entries with a doubled separator. The game never matches them, so
    /// they exclude nothing: every asset they name is still **Included**.
    public var phantomExclusions: [String] = []
    /// **Game-side files** that exist but could not be read; their states read as empty.
    public var gameSideProblems: [GameSideFileProblem] = []

    public func package(_ id: Package.ID) -> Package? {
        packages.first { $0.id == id }
    }
}

/// The numeric Steam id of a Workshop item.
public struct WorkshopID: RawRepresentable, Hashable, Comparable, Sendable, CustomStringConvertible,
    ExpressibleByIntegerLiteral
{
    public var rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public init(_ rawValue: UInt64) { self.rawValue = rawValue }
    public init(integerLiteral value: UInt64) { rawValue = value }

    /// Reads a Workshop folder name or record key; `nil` unless it is all digits.
    init?(_ text: some StringProtocol) {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }), let value = UInt64(text) else { return nil }
        rawValue = value
    }

    public var description: String { String(rawValue) }

    public static func < (lhs: WorkshopID, rhs: WorkshopID) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// One installed folder of content.
public struct Package: Sendable, Equatable, Identifiable {
    public enum ID: Sendable, Hashable {
        /// A Workshop package is always keyed by its id, never by its folder.
        case workshop(WorkshopID)
        /// A local package is keyed by its normalised folder path.
        case local(String)
    }

    public var id: ID
    public var source: PackageSource
    /// The package's folder; for a loose `.crp` directly in `Addons/Assets`, the file itself.
    public var folder: URL
    /// The folder's normalised path: forward slashes, single separators, no trailing slash.
    public var path: String
    /// The folder's path inside its source folder, such as the Workshop id or the folder name.
    public var relativePath: String
    /// The folder's path as the game builds it, under the roots' ``Roots/seenByGame`` paths.
    /// The `.enabled` key hashes it, and `ModConfig.xml` names the mod by it.
    public var gamePath: String
    public var mod: Mod?
    /// What the **Game-side files** say about the package's **Mod**: **Included**, load order,
    /// and **Enabled** or no flag. Present when the package has a mod or `ModConfig.xml` names
    /// its folder.
    public var modState: ModState?
    public var assets: [Asset]
    /// The total size of every file in the folder, in bytes.
    public var size: Int64
    /// The package holds Harmony, Patch Loader or the **Companion mod**, which must stay on.
    public var isRequired: Bool
    /// Steam's record of a Workshop package; `nil` for local packages.
    public var workshopItem: WorkshopItem?
    /// When a file in the folder was last written, the newest of them, as Skyve dates a
    /// package's download ("Date Subscribed"); `nil` for an empty folder.
    public var localTime: Date?
}

/// Where a package was found.
public enum PackageSource: Sendable, Hashable, CaseIterable {
    /// The **Workshop folder**.
    case workshop
    /// `Addons/Mods` in the **Game data folder**.
    case localMods
    /// The game's own `Files/Mods`.
    case gameMods
    /// `Addons/Assets` in the **Game data folder**.
    case localAssets
}

/// A package's code plugin: every DLL in it.
public struct Mod: Sendable, Equatable {
    /// The DLL name of the assembly that implements `IUserMod`, else the folder name for a
    /// local package or the first DLL's name.
    public var name: String
    /// The version of the main DLL's assembly, or `nil` when it can't be read.
    public var version: AssemblyVersion?
    /// The main DLL's path in the package: the one that implements `IUserMod`, else the first.
    public var mainDLL: String
    /// Every DLL in the package, sorted by path.
    public var dlls: [ModDLL]
}

public struct ModDLL: Sendable, Equatable {
    /// The DLL's path in the package.
    public var relativePath: String
    /// The assembly name from its metadata, or `nil` when it isn't a readable .NET assembly.
    public var assemblyName: String?
    public var version: AssemblyVersion?
    /// It holds a type that implements the game's `ICities.IUserMod`.
    public var isUserMod: Bool
}

/// A `.crp` file in a package.
public struct Asset: Sendable, Equatable {
    /// The name the **Companion mod** cached for it, else its file name without `.crp`.
    public var name: String
    public var fileName: String
    /// The file's normalised path.
    public var path: String
    /// The file's path in the package.
    public var relativePath: String
    /// The file's path as the game builds it. `AssetConfig.xml` names an excluded asset by it.
    public var gamePath: String
    public var size: Int64
    /// **Included** unless `AssetConfig.xml` lists it. A **Phantom exclusion** never matches.
    public var isIncluded = true
    /// When the file was last written, as Skyve dates an asset.
    public var localTime: Date?
}

/// A .NET assembly version.
public struct AssemblyVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var major: UInt16
    public var minor: UInt16
    public var build: UInt16
    public var revision: UInt16

    public var description: String { "\(major).\(minor).\(build).\(revision)" }

    public static func < (lhs: AssemblyVersion, rhs: AssemblyVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.build, lhs.revision) < (rhs.major, rhs.minor, rhs.build, rhs.revision)
    }
}

/// Steam's local record of one Workshop item, from `appworkshop_255710.acf`.
public struct WorkshopItem: Sendable, Equatable {
    public var subscription: SubscriptionState
    /// The downloaded version's manifest id.
    public var manifest: UInt64?
    /// The newest manifest id Steam knows of. It differs from ``manifest`` when an update is waiting.
    public var latestManifest: UInt64?
    public var timeUpdated: Date?
    public var latestTimeUpdated: Date?
}

public enum SubscriptionState: Sendable, Hashable {
    /// Steam's Workshop record lists the item.
    case subscribed
    /// The folder is there but Steam's record doesn't list it: a leftover.
    case notSubscribed
    /// Steam's Workshop record could not be read.
    case unknown
}

/// The app-wide flags in Steam's Workshop record.
public struct WorkshopRecordState: Sendable, Equatable {
    public var needsUpdate: Bool
    public var needsDownload: Bool

    public init(needsUpdate: Bool, needsDownload: Bool) {
        self.needsUpdate = needsUpdate
        self.needsDownload = needsDownload
    }
}

extension Core {
    public func library() async -> Library {
        LibraryScan(roots: roots).library().joined(with: GameSideFiles(gameData: roots.gameData))
    }
}
