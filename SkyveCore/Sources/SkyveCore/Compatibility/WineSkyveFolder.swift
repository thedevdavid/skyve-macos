import Foundation

/// One bottle user's Wine Skyve folder, `<bottle>/drive_c/users/<user>/AppData/Local/Skyve-CS1/`.
/// Only read. A missing bottles folder, bottle or file is normal.
package struct WineSkyveFolder: Sendable, Equatable {
    package var bottle: String
    package var user: String
    package var url: URL

    /// The folder's path below a bottle user's folder.
    package static let pathInUserFolder = "AppData/Local/Skyve-CS1"

    /// The files a **Compatibility snapshot** is imported from.
    package enum CompatibilityFile: String, CaseIterable, Sendable {
        /// Skyve's compatibility catalogue. A folder without it has nothing to import.
        case catalogue = "CompatibilityDataCache.json"
        /// The report items the player snoozed in Wine Skyve.
        case snoozed = "CompatibilitySnoozed.json"
        /// Skyve's cache of public Steam data about Workshop items, with their required items.
        case steamMods = "SteamModsCache.json"
        /// Skyve's cache of the game's DLCs, with their names.
        case steamDLCs = "SteamDlcsCache.json"
    }

    /// Every bottle user's Wine Skyve folder that exists, sorted by bottle and user.
    package static func all(in bottles: URL) -> [WineSkyveFolder] {
        folders(in: bottles).flatMap { bottle in
            folders(in: bottle.appending(path: "drive_c/users", directoryHint: .isDirectory)).compactMap { user in
                let url = user.appending(path: pathInUserFolder, directoryHint: .isDirectory)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory),
                      isDirectory.boolValue
                else { return nil }
                return WineSkyveFolder(bottle: bottle.lastPathComponent, user: user.lastPathComponent, url: url)
            }
        }
    }

    package func file(_ file: CompatibilityFile) -> URL {
        url.appending(path: file.rawValue)
    }

    private static func folders(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
