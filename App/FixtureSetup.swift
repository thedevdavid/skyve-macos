#if DEBUG
import Foundation
import SkyveCore

/// A Debug-only run on a folder in the fixture layout instead of the live folders, for the
/// screenshot run.
///
/// Launch argument `-SkyveFixtures <folder>`: open the core on that folder, with a new app
/// storage folder beside the roots, nothing running and Steam answered from the recorded
/// response, so runs are repeatable and nothing reaches the network. Pass a temporary copy of
/// `SkyveCore/Fixtures`, never the committed folder, because the app storage folder is written.
enum FixtureSetup {
    /// The fixtures folder the launch asks for, or `nil` for a normal run.
    static var requestedFolder: URL? {
        UserDefaults.standard.string(forKey: "SkyveFixtures").map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    static func setup(in fixtures: URL) -> AppSetup {
        // The same layout as `FixtureLayout.roots(in:)` in the core's FixtureSupport target,
        // which the app can't link; a FixtureSupportTests check keeps the paths in step.
        let roots = Roots(
            gameInstall: fixtures.appending(path: "Steam/steamapps/common/Cities_Skylines", directoryHint: .isDirectory),
            steam: fixtures.appending(path: "Steam", directoryHint: .isDirectory),
            workshop: fixtures.appending(path: "Steam/steamapps/workshop/content/255710", directoryHint: .isDirectory),
            gameData: fixtures.appending(path: "GameData", directoryHint: .isDirectory),
            crossOverBottles: fixtures.appending(path: "CrossOver/Bottles", directoryHint: .isDirectory),
            // Optional: the committed fixtures have no game log, but a run can add one.
            unityLogs: fixtures.appending(path: "Logs/Unity", directoryHint: .isDirectory),
            gamePaths: Roots.standardLocations(home: URL(filePath: "/Users/fixture", directoryHint: .isDirectory)).seenByGame,
            // Beside the roots, never under one, so it goes when the copy does.
            appStorage: fixtures.appending(path: "AppStorage", directoryHint: .isDirectory)
        )
        return AppSetup(
            roots: roots,
            processProbe: NothingRunning(),
            steamClient: RecordedSteamClient(response: fixtures.appending(path: "SteamWebAPI/GetPublishedFileDetails.json"))
        )
    }
}

/// A process probe that always says neither the game nor Skyve.exe runs.
private struct NothingRunning: ProcessProbe {
    private static let nothing = RunningProcesses(isGameRunning: false, isSkyveRunning: false)

    func runningProcesses() async -> RunningProcesses { Self.nothing }

    func processUpdates(recheckingOn recheck: some AsyncSequence<Void, Never> & Sendable) -> AsyncStream<RunningProcesses> {
        AsyncStream { $0.yield(Self.nothing) }
    }
}

/// Answers every Steam Web API post with the fixtures' recorded `GetPublishedFileDetails`
/// response, and every store request with no apps, so nothing reaches the network.
private struct RecordedSteamClient: SteamHTTPClient {
    var response: URL

    func post(_ url: URL, form: [URLQueryItem]) async throws -> Data {
        try Data(contentsOf: response)
    }

    func get(_ url: URL, query: [URLQueryItem]) async throws -> Data {
        Data("{}".utf8)
    }
}
#endif
