import FixtureSupport
import Foundation
import SkyveCore

/// A throwaway copy of the four roots in a new temporary folder, laid out like a real Mac.
///
/// Change-stream tests write here, never in the committed fixtures or the live folders.
final class TemporaryRoots {
    let folder: URL
    let roots: Roots

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-macos-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots = FixtureLayout.roots(in: folder)
        for path in [
            "GameData/Skyve/Profiles",
            "GameData/Addons/Mods/LocalMod",
            "GameData/Addons/Assets/LocalAsset",
            "Steam/steamapps/common/Cities_Skylines",
            "Steam/steamapps/workshop/content/255710/1111111111",
            "Steam/steamapps/workshop/content/255710/2222222222",
        ] {
            try FileManager.default.createDirectory(
                at: folder.appending(path: path, directoryHint: .isDirectory),
                withIntermediateDirectories: true
            )
        }
        try write("", to: "GameData/userGameState.cgs")
        try write("", to: "Steam/steamapps/workshop/appworkshop_255710.acf")
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes `contents` to a file at `path` inside the temporary folder.
    func write(_ contents: String, to path: String) throws {
        try Data(contents.utf8).write(to: folder.appending(path: path))
    }
}
