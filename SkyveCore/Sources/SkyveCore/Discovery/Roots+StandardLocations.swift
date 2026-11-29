import Foundation

extension Roots {
    /// The standard macOS locations under a home folder, before any discovery: Steam in
    /// Application Support with the game in its default library, CrossOver's bottles folder,
    /// Unity's logs folder and the app's own storage folder.
    /// ``discover(home:overrides:)`` starts from these and finds the game in whichever Steam library
    /// holds it.
    public static func standardLocations(home: URL) -> Roots {
        let applicationSupport = home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        let steam = applicationSupport.appending(path: "Steam", directoryHint: .isDirectory)
        return Roots(
            gameInstall: steam.appending(path: "steamapps/common/Cities_Skylines", directoryHint: .isDirectory),
            steam: steam,
            workshop: steam.appending(path: "steamapps/workshop/content/255710", directoryHint: .isDirectory),
            gameData: applicationSupport.appending(path: "Colossal Order/Cities_Skylines", directoryHint: .isDirectory),
            crossOverBottles: applicationSupport.appending(path: "CrossOver/Bottles", directoryHint: .isDirectory),
            unityLogs: home.appending(path: "Library/Logs/Unity", directoryHint: .isDirectory),
            appStorage: applicationSupport.appending(path: "com.thedevdavid.skyve-macos", directoryHint: .isDirectory)
        )
    }
}

/// The folders the player chose in Settings in place of the ones discovery finds, as Skyve's
/// folder settings: the game install, the **Game data folder** and Steam. `nil` keeps what
/// discovery finds.
public struct FolderOverrides: Sendable, Hashable {
    public var gameInstall: URL?
    public var gameData: URL?
    public var steam: URL?

    public init(gameInstall: URL? = nil, gameData: URL? = nil, steam: URL? = nil) {
        self.gameInstall = gameInstall
        self.gameData = gameData
        self.steam = steam
    }
}

extension Roots {
    /// These roots with the player's chosen folders in place. A chosen Steam folder is where
    /// the game is then looked for, unless the game install is chosen too. A chosen game install
    /// brings its **Workshop folder** with it, `workshop/content/255710` beside `common` in the
    /// same `steamapps` folder, as Skyve finds it from its game path. Every other root is kept.
    public func overriding(_ overrides: FolderOverrides) -> Roots {
        var roots = self
        if let steam = overrides.steam { roots.steam = steam }
        if let gameData = overrides.gameData { roots.gameData = gameData }
        guard let gameInstall = overrides.gameInstall else { return roots.locatingGame() }
        roots.gameInstall = gameInstall
        let library = gameInstall.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        roots.workshop = library.appending(path: SteamLibraries.workshopPath, directoryHint: .isDirectory)
        return roots
    }
}
