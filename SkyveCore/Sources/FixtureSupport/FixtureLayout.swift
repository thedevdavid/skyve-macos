import Foundation
import SkyveCore

/// The folder layout shared by the committed fixtures and the capture tool's output.
///
/// It mirrors a real Mac: the game install and the **Workshop folder** sit inside the Steam
/// folder, and the **Game data folder** stands alone.
public enum FixtureLayout {
    public static let steam = "Steam"
    public static let gameInstall = "Steam/steamapps/common/Cities_Skylines"
    public static let workshop = "Steam/steamapps/workshop/content/255710"
    public static let gameData = "GameData"
    public static let crossOverBottles = "CrossOver/Bottles"
    /// Unity's logs folder. The committed fixtures have none; tests that need a game log
    /// write one here in a temporary copy.
    public static let unityLogs = "Logs/Unity"

    /// Every root, relative to the fixtures folder.
    public static let rootPaths = [gameInstall, steam, workshop, gameData, crossOverBottles]

    /// The committed fixtures, `SkyveCore/Fixtures/`, found from this source file so tests
    /// need no bundle resources.
    public static let committedFolder = URL(filePath: #filePath)
        .deletingLastPathComponent() // FixtureSupport
        .deletingLastPathComponent() // Sources
        .deletingLastPathComponent() // SkyveCore
        .appending(path: "Fixtures", directoryHint: .isDirectory)

    /// The core's roots for a folder in this layout.
    ///
    /// The files in it name the roots by `gamePaths`: for the committed fixtures and their
    /// copies, the standard locations under ``home``. A live suite passes the paths of the Mac
    /// it copied from.
    public static func roots(in folder: URL, gamePaths: GamePaths = fixtureGamePaths) -> Roots {
        Roots(
            gameInstall: folder.appending(path: gameInstall, directoryHint: .isDirectory),
            steam: folder.appending(path: steam, directoryHint: .isDirectory),
            workshop: folder.appending(path: workshop, directoryHint: .isDirectory),
            gameData: folder.appending(path: gameData, directoryHint: .isDirectory),
            crossOverBottles: folder.appending(path: crossOverBottles, directoryHint: .isDirectory),
            unityLogs: folder.appending(path: unityLogs, directoryHint: .isDirectory),
            gamePaths: gamePaths
        )
    }

    /// The paths the fixture files name the roots by: the standard locations under ``home``.
    public static var fixtureGamePaths: GamePaths {
        Roots.standardLocations(home: URL(filePath: home, directoryHint: .isDirectory)).seenByGame
    }

    /// The home folder every fixture path is rewritten to.
    public static let home = "/Users/fixture"
    /// The username in ``home``.
    public static let username = "fixture"
    /// The Steam id every real Steam id is rewritten to. ``LeakScanner`` accepts it.
    public static let steamID = "76561190000000000"
    /// The placeholder Steam id of the `number`th distinct author in a captured compatibility
    /// file, such as `76561190000000001`. ``LeakScanner`` accepts it.
    public static func authorSteamID(_ number: Int) -> String {
        let digits = String(number)
        return "7656119" + String(repeating: "0", count: 10 - digits.count) + digits
    }
    /// The 32-bit Steam account id every real one is rewritten to, as in a Workshop record's
    /// `subscribedby`. ``LeakScanner`` accepts it.
    public static let steamAccount = "10000000"
}
