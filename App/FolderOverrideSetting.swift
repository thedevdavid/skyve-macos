import Foundation
import SkyveCore

/// The folders the player chose in Settings in place of the ones discovery finds: the game
/// install, the **Game data folder** and Steam, each stored as a path under its raw value, the
/// `UserDefaults` key, empty for none. The app
/// opens the core on them at its next start.
enum FolderOverrideSetting: String {
    case gameInstall = "FolderOverrideGameInstall"
    case gameData = "FolderOverrideGameData"
    case steam = "FolderOverrideSteam"

    /// The stored choices.
    static var overrides: FolderOverrides {
        FolderOverrides(gameInstall: gameInstall.url, gameData: gameData.url, steam: steam.url)
    }

    private var url: URL? {
        guard let path = UserDefaults.standard.string(forKey: rawValue), !path.isEmpty else { return nil }
        return URL(filePath: path, directoryHint: .isDirectory)
    }
}
