import Foundation
import SkyveCore

/// A copy of this Mac's live game, Workshop and game data folders in a new temporary folder,
/// laid out like the fixtures, for the live suite in `Tests/LiveFixtures/`. It is deleted when
/// the value goes away.
///
/// The live folders are only read. On APFS each copy is a clone, so even the whole Workshop
/// folder copies fast and takes no space. The copy's files still name the live paths, so its
/// roots carry the live ``GamePaths``. It has its own app storage folder and no CrossOver
/// bottles, so a core opened on it with writes allowed can't reach a bottle.
public final class LiveClone {
    public let folder: URL
    /// The roots the copy was made from.
    public let live: Roots

    public init(of live: Roots) throws {
        self.live = live
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-live-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard !FixtureCapture.isInsideLiveFolder(folder, live: live) else { throw LiveCloneError.insideLiveFolder(folder) }
        let layout = FixtureLayout.roots(in: folder)
        let mods = "Cities.app/Contents/Resources/Files/Mods"
        let copies = [
            (live.steam.appending(path: FixtureCapture.workshopRecordPath), layout.steam.appending(path: FixtureCapture.workshopRecordPath)),
            (live.workshop, layout.workshop),
            (live.gameData, layout.gameData),
            (live.gameInstall.appending(path: mods), layout.gameInstall.appending(path: mods)),
        ]
        do {
            for (from, to) in copies {
                try Self.copy(from, to: to)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The copy's roots: the live paths as the game names them, an app storage folder inside
    /// the copy, and no bottles.
    public var roots: Roots {
        var roots = FixtureLayout.roots(in: folder, gamePaths: live.seenByGame)
        roots.crossOverBottles = nil
        roots.appStorage = folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        return roots
    }

    /// Copies `source`, when it exists.
    private static func copy(_ source: URL, to destination: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path(percentEncoded: false)) else { return }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: destination)
    }
}

public enum LiveCloneError: Error, Equatable {
    case insideLiveFolder(URL)
}
