import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// Runs the capture against a made-up "live" tree in a temporary folder. It never touches
/// the real live folders.
@Suite("Fixture capture")
final class FixtureCaptureTests {
    let sandbox: URL
    let home: URL
    let live: Roots
    let output: URL

    init() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appending(path: "skyve-capture-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        home = sandbox.appending(path: "Users/jane", directoryHint: .isDirectory)
        live = .standardLocations(home: home)
        output = sandbox.appending(path: "out", directoryHint: .isDirectory)

        let homePath = home.path(percentEncoded: false).trimmingSuffix("/")
        try write("CurrentPlayset", "Main", in: live.gameData.appending(path: "Skyve"))
        try write(
            "ModConfig.xml",
            "<ModConfig><Path>\(homePath)/Library/Application Support/Steam/steamapps/workshop/content/255710/111</Path></ModConfig>",
            in: live.gameData.appending(path: "Skyve")
        )
        try write("Main.json", #"{"Path": "Z:\\Users\\jane\\AppData"}"#, in: live.gameData.appending(path: "Skyve/Profiles"))
        var gameState = SettingsFile(version: 4)
        gameState.bools = [
            .init(key: SettingsString(EnabledKey.forMod(at: "\(homePath)/Library/Application Support/Steam/steamapps/workshop/content/255710/111")), value: true),
            .init(key: SettingsString(EnabledKey.forMod(at: "\(homePath)/Library/Application Support/Steam/steamapps/workshop/content/255710/222")), value: false),
            .init(key: SettingsString("Gone123.enabled"), value: true),
            .init(key: SettingsString("pdxLoginUsed"), value: true),
        ]
        gameState.strings = [
            .init(key: SettingsString("pdx_acc_sid"), value: SettingsString("secret-session")),
            .init(key: SettingsString("abc.authorID"), value: SettingsString("76561198012345678")),
        ]
        try FileManager.default.createDirectory(at: live.gameData, withIntermediateDirectories: true)
        try gameState.bytes.write(to: live.gameData.appending(path: "userGameState.cgs"))
        try write("libraryfolders.vdf", #""path" "\#(homePath)/Library/Application Support/Steam""#, in: live.steam.appending(path: "steamapps"))
        try write(
            "appworkshop_255710.acf",
            "\"steamid\" \"76561198012345678\"\n\"subscribedby\"\t\t\"79300001\"",
            in: live.steam.appending(path: "steamapps/workshop")
        )
        try write("AssetInfoCache.xml", "<AssetInfoCache><Path>\(homePath)/x.crp</Path></AssetInfoCache>", in: live.gameData.appending(path: "Skyve"))
        try write("Mod.dll", "MZ binary", in: live.workshop.appending(path: "111"))
        try write("Thing.crp", "CRAP", in: live.workshop.appending(path: "222"))
        try write(
            "SessionSettings.json",
            #"{"CurrentProfile": "Main"}"#,
            in: try #require(live.crossOverBottles).appending(path: "Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1")
        )
        try write(
            "CompatibilityDataCache.json",
            "{\r\n  \"Packages\": [\r\n    {\r\n      \"SteamId\": 111,\r\n      \"AuthorId\": 76561198012345678,\r\n    }\r\n  ],\r\n"
                + "  \"Authors\": [\r\n    {\r\n      \"SteamId\": 76561198012345678,\r\n      \"Retired\": false\r\n    }\r\n  ]\r\n}",
            in: try #require(live.crossOverBottles).appending(path: "Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1")
        )
    }

    @Test("flags the live Steam account wherever it is left in the output")
    func flagsLiveAccount() throws {
        try write("Credits.txt", "made by 79300001", in: live.workshop.appending(path: "111"))
        let report = try capture(["111"])
        #expect(report.leaks.map(\.kind) == [.steamAccount])
    }

    @Test("rewrites the home path to /Users/fixture and replaces Steam ids")
    func rewritesPersonalData() throws {
        _ = try capture([])

        #expect(try read("GameData/Skyve/ModConfig.xml").contains("<Path>/Users/fixture/Library/Application Support/Steam/"))
        #expect(try read("GameData/Skyve/Profiles/Main.json") == #"{"Path": "Z:\\Users\\fixture\\AppData"}"#)
        #expect(try read("Steam/steamapps/libraryfolders.vdf") == #""path" "/Users/fixture/Library/Application Support/Steam""#)
        #expect(
            try read("Steam/steamapps/workshop/appworkshop_255710.acf")
                == "\"steamid\" \"76561190000000000\"\n\"subscribedby\"\t\t\"\(FixtureLayout.steamAccount)\""
        )
    }

    @Test("recomputes the .enabled keys of captured mods for the rewritten home path")
    func rekeysEnabledFlags() async throws {
        let report = try capture(["111"])

        let files = await Core.open(roots: FixtureLayout.roots(in: output), processProbe: NoProcesses()).gameSideFiles()
        let workshop = "/Users/fixture/Library/Application Support/Steam/steamapps/workshop/content/255710"
        #expect(files.modState(at: "\(workshop)/111").enabled == .enabled)
        #expect(files.modState(at: "\(workshop)/222").enabled == .noFlag)
        #expect(files.problems.isEmpty)
        #expect(report.unmatchedEnabledKeys == ["Gone123.enabled"])
        #expect(report.copied.contains("GameData/userGameState.cgs"))
    }

    @Test("leaves Paradox account state out of userGameState.cgs and replaces Steam ids")
    func dropsSecretsFromGameState() throws {
        let report = try capture([])

        let bytes = try Data(contentsOf: output.appending(path: "GameData/userGameState.cgs"))
        #expect(bytes.firstRange(of: Data("secret-session".utf8)) == nil)
        #expect(bytes.firstRange(of: Data("pdx_acc_sid".utf8)) == nil)
        #expect(bytes.firstRange(of: Data("pdxLoginUsed".utf8)) == nil)
        #expect(bytes.firstRange(of: Data("76561190000000000".utf8)) != nil)
        #expect(report.leaks.isEmpty)
    }

    @Test("leaves the live files untouched")
    func leavesLiveUntouched() throws {
        let before = try snapshot(of: home)
        _ = try capture(["111", "222"])
        #expect(try snapshot(of: home) == before)
    }

    @Test("refuses to write inside a live folder")
    func refusesLiveOutput() {
        let capture = FixtureCapture(live: live, homePath: home.path(percentEncoded: false))
        #expect(throws: FixtureCaptureError.outputInsideLiveFolder) {
            try capture.capture(into: live.gameData.appending(path: "Skyve/out"), request: CaptureRequest(items: ItemSet(workshopIDs: [])))
        }
        #expect(throws: FixtureCaptureError.outputInsideLiveFolder) {
            try capture.capture(into: try #require(live.crossOverBottles).appending(path: "out"), request: CaptureRequest(items: ItemSet(workshopIDs: [])))
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: sandbox)
    }

    // MARK: Helpers

    private func capture(_ ids: Set<String>) throws -> CaptureReport {
        try FixtureCapture(live: live, homePath: home.path(percentEncoded: false)).capture(
            into: output,
            request: CaptureRequest(items: ItemSet(workshopIDs: ids))
        )
    }

    private func write(_ name: String, _ text: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    private func read(_ path: String) throws -> String {
        try String(decoding: Data(contentsOf: output.appending(path: path)), as: UTF8.self)
    }

    private func snapshot(of folder: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                files[url.path(percentEncoded: false)] = try Data(contentsOf: url)
            }
        }
        return files
    }
}

/// The capture tests never look at processes.
private struct NoProcesses: ProcessProbe {
    func runningProcesses() async -> RunningProcesses {
        RunningProcesses(isGameRunning: false, isSkyveRunning: false)
    }

    func processUpdates(recheckingOn recheck: some AsyncSequence<Void, Never> & Sendable) -> AsyncStream<RunningProcesses> {
        AsyncStream { $0.finish() }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
