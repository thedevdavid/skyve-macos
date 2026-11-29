import Foundation

/// The folders the core reads from: four required roots, the optional CrossOver bottles and
/// Unity's logs folder, plus the app's own storage folder.
///
/// On a real Mac they are discovered; tests pass fixture folders.
public struct Roots: Sendable, Hashable {
    /// The game install, `…/steamapps/common/Cities_Skylines`.
    public var gameInstall: URL
    /// The macOS Steam folder, `~/Library/Application Support/Steam`.
    public var steam: URL
    /// The **Workshop folder**, `…/steamapps/workshop/content/255710`.
    public var workshop: URL
    /// The **Game data folder**, `~/Library/Application Support/Colossal Order/Cities_Skylines`.
    public var gameData: URL
    /// CrossOver's bottles folder, `~/Library/Application Support/CrossOver/Bottles`, where Wine
    /// Skyve keeps its private state. Only read. `nil`, or a folder that doesn't exist, is normal.
    public var crossOverBottles: URL?
    /// Unity's logs folder, `~/Library/Logs/Unity`, where the game writes `Player.log`. Only
    /// read. `nil`, or a folder that doesn't exist, is normal.
    public var unityLogs: URL?
    /// The paths the game itself names these roots by in its files, when they differ from the
    /// folders read here: a copy of a Mac's files names the original folders. `nil` means the
    /// folders' own paths. See ``seenByGame``.
    public var gamePaths: GamePaths?
    /// The app's own storage folder, `~/Library/Application Support/com.thedevdavid.skyve-macos`,
    /// the only place the core may write today. Each area keeps its files in its own subfolder.
    /// `nil` means nothing can be stored; tests pass a temporary folder.
    public var appStorage: URL?

    public init(
        gameInstall: URL,
        steam: URL,
        workshop: URL,
        gameData: URL,
        crossOverBottles: URL? = nil,
        unityLogs: URL? = nil,
        gamePaths: GamePaths? = nil,
        appStorage: URL? = nil
    ) {
        self.gameInstall = gameInstall
        self.steam = steam
        self.workshop = workshop
        self.gameData = gameData
        self.crossOverBottles = crossOverBottles
        self.unityLogs = unityLogs
        self.gamePaths = gamePaths
        self.appStorage = appStorage
    }
}

extension Roots {
    /// Every root that is set, the app's own storage folder aside: the folders this app reads
    /// and never exports into.
    public var everyRoot: [URL] {
        [gameInstall, steam, workshop, gameData, crossOverBottles, unityLogs].compactMap(\.self)
    }
}
