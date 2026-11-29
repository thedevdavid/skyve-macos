import Foundation

/// The exact path strings the game builds for the roots it names in its files: the game
/// install, the **Workshop folder** and the **Game data folder**. Absolute macOS paths with
/// forward slashes and no trailing slash.
///
/// `.enabled` keys hash these strings, and `ModConfig.xml`, `AssetConfig.xml` and the playsets
/// name mods and assets under them.
public struct GamePaths: Sendable, Hashable {
    public var gameInstall: String
    public var workshop: String
    public var gameData: String

    public init(gameInstall: String, workshop: String, gameData: String) {
        self.gameInstall = gameInstall
        self.workshop = workshop
        self.gameData = gameData
    }

    /// The game's built-in mods folder, inside the game install.
    static let gameModsFolder = "Cities.app/Contents/Resources/Files/Mods"
    /// The local mods folder, inside the **Game data folder**.
    static let localModsFolder = "Addons/Mods"
    /// The local assets folder, inside the **Game data folder**.
    static let localAssetsFolder = "Addons/Assets"

    var gameMods: String { "\(gameInstall)/\(Self.gameModsFolder)" }
    var localMods: String { "\(gameData)/\(Self.localModsFolder)" }
    var localAssets: String { "\(gameData)/\(Self.localAssetsFolder)" }

    /// A folder's path as the game writes it: no trailing slash, nothing else changed.
    static func path(of url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

extension Roots {
    /// The paths the game names these roots by: ``gamePaths`` when set, else the folders' own
    /// paths.
    public var seenByGame: GamePaths {
        gamePaths ?? GamePaths(
            gameInstall: GamePaths.path(of: gameInstall),
            workshop: GamePaths.path(of: workshop),
            gameData: GamePaths.path(of: gameData)
        )
    }
}
