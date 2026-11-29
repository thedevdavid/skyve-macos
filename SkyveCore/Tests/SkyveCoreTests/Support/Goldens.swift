import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// One snapshot of the user's own Wine Skyve run in `Fixtures/Goldens/`, captured by
/// `tools/capture-goldens.sh`, copied into a temporary folder with the shared package tree and
/// opened with writes allowed. The committed goldens are never written.
final class GoldenRun {
    static let folder = FixtureLayout.committedFolder.appending(path: "Goldens", directoryHint: .isDirectory)

    let folder: URL
    let roots: Roots

    /// The Game data files a golden compares: everything Skyve and the app write. Skyve's own
    /// caches and the local mods' placeholders are left out.
    static let comparedFiles = [
        "Skyve/CurrentPlayset", "Skyve/ModConfig.xml", "Skyve/AssetConfig.xml", "Skyve/DlcConfig.xml",
        "Skyve/SubscriptionTransfer.xml", "userGameState.cgs", "LoadingScreenModRevisited.xml",
    ]

    init(before snapshot: String) throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-golden-\(UUID().uuidString)", directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try manager.copyItem(at: Self.folder.appending(path: "Packages/Steam"), to: folder.appending(path: FixtureLayout.steam))
        let record = "Steam/steamapps/workshop/appworkshop_255710.acf"
        try manager.copyItem(at: Self.folder.appending(path: "\(snapshot)/\(record)"), to: folder.appending(path: record))
        try manager.copyItem(at: Self.folder.appending(path: "\(snapshot)/GameData"), to: folder.appending(path: FixtureLayout.gameData))
        var roots = FixtureLayout.roots(in: folder)
        roots.crossOverBottles = nil
        roots.appStorage = folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        self.roots = roots
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    func core() -> Core {
        Core.open(roots: roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
    }

    /// Each compared file and playset, by its path in the Game data folder, as this run has it now.
    func files() -> [String: Data] {
        Self.files(in: roots.gameData)
    }

    /// Each compared file and playset in a golden snapshot.
    static func files(of snapshot: String) -> [String: Data] {
        files(in: folder.appending(path: "\(snapshot)/GameData", directoryHint: .isDirectory))
    }

    private static func files(in gameData: URL) -> [String: Data] {
        let profiles = (try? FileManager.default.contentsOfDirectory(atPath: gameData.appending(path: "Skyve/Profiles").path(percentEncoded: false))) ?? []
        var files: [String: Data] = [:]
        for path in comparedFiles + profiles.map({ "Skyve/Profiles/\($0)" }) {
            files[path] = FileManager.default.contents(atPath: gameData.appending(path: path).path(percentEncoded: false))
        }
        return files
    }

    /// A playset's `LastUsed` in a golden snapshot, as the moment and the offset it was written in.
    static func lastUsed(of playset: String, in snapshot: String) throws -> (date: Date, timeZone: TimeZone) {
        let text = try #require(files(of: snapshot)["Skyve/Profiles/\(playset).json"].map { String(decoding: $0, as: UTF8.self) })
        let match = try #require(text.firstMatch(of: /"LastUsed": "(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.(\d+))?([+-])(\d\d):(\d\d)"/)?.output)
        let offset = (Int(match.9)! * 3600 + Int(match.10)! * 60) * (match.8 == "-" ? -1 : 1)
        let timeZone = try #require(TimeZone(secondsFromGMT: offset))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3), hour: Int(match.4), minute: Int(match.5), second: Int(match.6))
        let whole = try #require(calendar.date(from: parts))
        return (whole.addingTimeInterval(match.7.map { Double("0.\($0)")! } ?? 0), timeZone)
    }
}
