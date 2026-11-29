import Foundation

/// One of the **Game-side files** in the **Game data folder**.
public enum GameSideFile: String, Sendable, CaseIterable, CustomStringConvertible {
    case userGameState = "userGameState.cgs"
    case modConfig = "Skyve/ModConfig.xml"
    case assetConfig = "Skyve/AssetConfig.xml"
    case dlcConfig = "Skyve/DlcConfig.xml"

    /// The path inside the **Game data folder**.
    public var relativePath: String { rawValue }
    public var description: String { rawValue }
}

/// A **Mod**'s flag in `userGameState.cgs`.
public enum EnabledFlag: Sendable, Equatable {
    case enabled
    case disabled
    /// The file has no `.enabled` key for this mod's path. The game reads a missing key as
    /// disabled and writes one only when the flag is set, so the mod is not **Enabled**; an
    /// **Apply** that keeps it off writes no key. See ADR 0003.
    case noFlag

    /// Whether the game treats the mod as **Enabled**.
    public var isEnabled: Bool { self == .enabled }
}

/// What the **Game-side files** say about one **Mod**.
public struct ModState: Sendable, Equatable {
    /// The mod path as the game builds it.
    public var path: String
    /// From `ModConfig.xml` `Excluded`. A mod with no entry is included.
    public var isIncluded: Bool
    /// From `ModConfig.xml`. Higher loads earlier; a mod with no entry has 0.
    public var loadOrder: Int
    /// From the mod's `.enabled` key in `userGameState.cgs`.
    public var enabled: EnabledFlag
}

/// A **Game-side file** that exists but could not be read.
public struct GameSideFileProblem: Sendable, Equatable, CustomStringConvertible {
    public var file: GameSideFile
    public var message: String

    public var description: String { "\(file) could not be read: \(message)" }
}

/// The parsed **Game-side files**: the **Included**/**Enabled** state they give each **Mod**
/// and **Asset**, the **Phantom exclusions**, and a round-trip check of each file.
///
/// A missing file is normal and reads as empty. A file that exists but can't be read is
/// reported in ``problems`` and also reads as empty.
public struct GameSideFiles: Sendable {
    /// One entry per `ModConfig.xml` entry, in file order.
    public let mods: [ModState]
    /// The `AssetConfig.xml` exclusions the game can match, in file order.
    public let excludedAssets: [String]
    /// The `AssetConfig.xml` entries with a doubled separator. The game never matches them.
    public let phantomExclusions: [String]
    /// The DLC app ids `DlcConfig.xml` removes.
    public let removedDLCs: [UInt32]
    /// For every file that was read: what writing it back unchanged would do. `.unchanged`
    /// means the writer reproduces its bytes exactly, so it would not be rewritten.
    public let roundTrip: [GameSideFile: FileWrite]
    /// Files that exist but could not be read.
    public let problems: [GameSideFileProblem]

    package let settings: SettingsFile?
    package let modConfig: ModConfig?
    package let assetConfig: AssetConfig?
    package let dlcConfig: DlcConfig?

    private let modEntries: [String: ModConfig.Entry]
    private let excludedAssetKeys: Set<String>

    /// What the files say about the **Mod** at a path, which must be the exact string the game
    /// builds: an absolute macOS path with no trailing slash.
    public func modState(at path: String) -> ModState {
        Self.modState(at: path, settings: settings, modEntries: modEntries)
    }

    private static func modState(at path: String, settings: SettingsFile?, modEntries: [String: ModConfig.Entry]) -> ModState {
        let entry = modEntries[GamePathComparison.key(path)]
        let flag: EnabledFlag = switch settings?.bool(forKey: EnabledKey.forMod(at: path)) {
        case true?: .enabled
        case false?: .disabled
        case nil: .noFlag
        }
        return ModState(
            path: path,
            isIncluded: !(entry?.isExcluded ?? false),
            loadOrder: Int(entry?.loadOrder ?? 0),
            enabled: flag
        )
    }

    /// Whether `ModConfig.xml` has an entry for the **Mod** at a path, compared as the game does.
    func namesMod(at path: String) -> Bool {
        modEntries[GamePathComparison.key(path)] != nil
    }

    /// Whether the **Asset** at a full path is **Included**: true unless `AssetConfig.xml`
    /// lists it, ignoring case and treating `\` and `/` as equal.
    public func isAssetIncluded(at path: String) -> Bool {
        !excludedAssetKeys.contains(GamePathComparison.key(path))
    }

    // MARK: Loading

    init(gameData: URL) {
        var problems: [GameSideFileProblem] = []
        var roundTrip: [GameSideFile: FileWrite] = [:]

        func read<Model>(
            _ file: GameSideFile,
            parse: (Data) throws -> Model,
            write: (Model) -> Data
        ) -> Model? {
            let url = gameData.appending(path: file.relativePath)
            guard let data = try? Data(contentsOf: url) else { return nil }
            do {
                let model = try parse(data)
                roundTrip[file] = FileWrite(existing: data, new: write(model))
                return model
            } catch {
                problems.append(GameSideFileProblem(file: file, message: "\(error)"))
                return nil
            }
        }

        settings = read(.userGameState, parse: SettingsFile.init(bytes:), write: \.bytes)
        modConfig = read(.modConfig, parse: ModConfig.init(document:), write: \.document)
        assetConfig = read(.assetConfig, parse: AssetConfig.init(document:), write: \.document)
        dlcConfig = read(.dlcConfig, parse: DlcConfig.init(document:), write: \.document)
        self.problems = problems
        self.roundTrip = roundTrip

        let entries = modConfig?.entries ?? []
        let modEntries = Dictionary(entries.map { (GamePathComparison.key($0.path), $0) }) { first, _ in first }
        self.modEntries = modEntries
        mods = entries.map { [settings] in Self.modState(at: $0.path, settings: settings, modEntries: modEntries) }

        let excluded = assetConfig?.excludedAssets ?? []
        excludedAssetKeys = Set(excluded.map(GamePathComparison.key))
        phantomExclusions = excluded.filter(Self.hasDoubledSeparator)
        excludedAssets = excluded.filter { !Self.hasDoubledSeparator($0) }
        removedDLCs = dlcConfig?.removedDLCs ?? []
    }

    /// Whether a path has a doubled separator, which makes an `AssetConfig.xml` entry a
    /// **Phantom exclusion**.
    static func hasDoubledSeparator(_ path: String) -> Bool {
        path.contains(/[\\\/]{2}/)
    }
}

extension Core {
    /// The parsed **Game-side files** in the **Game data folder**.
    public func gameSideFiles() async -> GameSideFiles {
        GameSideFiles(gameData: roots.gameData)
    }
}
