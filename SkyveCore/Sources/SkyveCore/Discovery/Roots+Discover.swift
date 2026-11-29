import Foundation

extension Roots {
    /// The roots on this Mac: Steam and the Game data folder at their standard places under
    /// `home`, and the game and its Workshop folder in whichever Steam library holds them, with
    /// the folders the player chose in their place.
    public static func discover(home: URL, overrides: FolderOverrides) -> Roots {
        standardLocations(home: home).overriding(overrides)
    }

    /// These roots with the game install and the Workshop folder moved to the Steam library
    /// that holds the game. The game is looked for in Steam's own library and in every library
    /// `libraryfolders.vdf` lists, libraries that list the game first. When none holds it,
    /// Steam's own library is assumed, so discovery reports the game as missing there. Every
    /// other root is kept.
    public func locatingGame() -> Roots {
        let library = SteamLibraries(steam: steam).gameLibrary ?? steam
        var roots = self
        roots.gameInstall = library.appending(path: SteamLibraries.gameInstallPath, directoryHint: .isDirectory)
        roots.workshop = library.appending(path: SteamLibraries.workshopPath, directoryHint: .isDirectory)
        return roots
    }
}

/// The Steam libraries named in `steamapps/libraryfolders.vdf`.
struct SteamLibraries {
    static let gameAppID = "255710"
    static let gameInstallPath = "steamapps/common/Cities_Skylines"
    static let workshopPath = "steamapps/workshop/content/\(gameAppID)"

    var steam: URL

    /// The first library whose `steamapps/common` holds the game.
    var gameLibrary: URL? {
        candidates.first { library in
            FileManager.default.directoryExists(at: library.appending(path: Self.gameInstallPath, directoryHint: .isDirectory))
        }
    }

    /// Libraries that list the game, then Steam's own library, then the rest, without duplicates.
    private var candidates: [URL] {
        let listed = listedLibraries
        let ordered = listed.filter(\.listsGame).map(\.folder) + [steam] + listed.filter { !$0.listsGame }.map(\.folder)
        var seen: Set<String> = []
        return ordered.filter { seen.insert($0.standardizedFileURL.path(percentEncoded: false)).inserted }
    }

    private var listedLibraries: [(folder: URL, listsGame: Bool)] {
        let file = steam.appending(path: "steamapps/libraryfolders.vdf")
        guard let data = try? Data(contentsOf: file) else { return [] }
        let root = KeyValues(parsing: String(decoding: data, as: UTF8.self))
        let folders = root["libraryfolders"] ?? root
        return folders.entries.compactMap { entry in
            guard let path = entry.value["path"]?.value, !path.isEmpty else { return nil }
            return (URL(filePath: path, directoryHint: .isDirectory), entry.value["apps"]?[Self.gameAppID] != nil)
        }
    }
}

extension FileManager {
    func directoryExists(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func fileExists(at url: URL) -> Bool {
        fileExists(atPath: url.path(percentEncoded: false))
    }
}
