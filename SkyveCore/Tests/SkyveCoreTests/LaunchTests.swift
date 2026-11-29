import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// The launch command is built and checked here, never run.
@Suite("Launch")
struct LaunchTests {
    struct NotReady: Error {
        var plan: LaunchPlan
    }

    /// A copy of the fixtures with a Steam app and a playset whose launch settings the test sets.
    final class Setup {
        let fixtures: TemporaryFixtures
        let steamApp: URL
        let probe: FakeProcessProbe

        init(gameRunning: Bool = false, skyveRunning: Bool = false) throws {
            fixtures = try TemporaryFixtures()
            steamApp = fixtures.url("Applications/Steam.app")
            try fixtures.write("", to: "Applications/Steam.app/Contents/MacOS/steam_osx")
            probe = FakeProcessProbe(gameRunning: gameRunning, skyveRunning: skyveRunning)
        }

        var core: Core { Core.open(roots: fixtures.roots, processProbe: probe) }

        /// Writes a playset named `Launcher` with these launch settings and makes it current.
        func currentPlayset(launchSettings: String) throws {
            try fixtures.write(#"{"LaunchSettings": {\#(launchSettings)}}"#, to: "GameData/Skyve/Profiles/Launcher.json")
            try fixtures.write("Launcher", to: "GameData/Skyve/CurrentPlayset")
        }

        func plan(refreshWorkshopPlaysets: Set<String> = []) async -> LaunchPlan {
            await core.launchPlan(steamApp: steamApp, refreshWorkshopPlaysets: refreshWorkshopPlaysets)
        }

        func command(refreshWorkshopPlaysets: Set<String> = []) async throws -> LaunchCommand {
            let plan = await plan(refreshWorkshopPlaysets: refreshWorkshopPlaysets)
            guard case .ready(let command) = plan else { throw NotReady(plan: plan) }
            return command
        }
    }

    // MARK: Through Steam

    @Test("launches through steam_osx inside Steam.app with -applaunch 255710")
    func launchesThroughSteam() async throws {
        let setup = try Setup()
        try setup.currentPlayset(launchSettings: "")
        let command = try await setup.command()
        #expect(command.executable == setup.steamApp.appending(path: "Contents/MacOS/steam_osx"))
        #expect(command.arguments == ["-applaunch", "255710"])
        #expect(command.workingDirectory == setup.steamApp.appending(path: "Contents/MacOS", directoryHint: .isDirectory))
        #expect(command.playsetName == "Launcher")
    }

    @Test("maps the Current playset's launch options, and Refresh Workshop kept outside it, to game arguments in Skyve's order")
    func mapsLaunchOptions() async throws {
        let setup = try Setup()
        try setup.currentPlayset(launchSettings: """
            "NoWorkshop": true, "ResetAssets": true, "NoAssets": true, "NoMods": true, "LHT": true,
            "DevUi": true, "NewAsset": true, "LoadAsset": true
            """)
        let command = try await setup.command(refreshWorkshopPlaysets: ["Launcher"])
        #expect(command.arguments == [
            "-applaunch", "255710", "-noWorkshop", "-reset-assets", "-noAssets", "-disableMods", "-LHT",
            "-enable-dev-ui", "-refreshWorkshop", "-newAsset", "-loadAsset",
        ])
        #expect(try await setup.command(refreshWorkshopPlaysets: ["Other"]).arguments.contains("-refreshWorkshop") == false)
    }

    // MARK: Saves and maps

    @Test("continues the last save when the playset's save file is missing")
    func continuesWhenSaveMissing() async throws {
        let setup = try Setup()
        try setup.currentPlayset(launchSettings: #""LoadSaveGame": true, "SaveToLoad": "/Users/fixture/gone.crp""#)
        #expect(try await setup.command().arguments == ["-applaunch", "255710", "-continuelastsave"])
    }

    @Test("loads the playset's save file when it exists, passing its path unquoted")
    func loadsExistingSave() async throws {
        let setup = try Setup()
        try setup.fixtures.write("", to: "Saves/My City.crp")
        let save = setup.fixtures.url("Saves/My City.crp").path(percentEncoded: false)
        try setup.currentPlayset(launchSettings: #""LoadSaveGame": true, "SaveToLoad": "\#(save)", "StartNewGame": true"#)
        #expect(try await setup.command().arguments == ["-applaunch", "255710", "--loadSave=\(save)"])
    }

    // MARK: Custom arguments

    @Test("appends custom arguments last, split on spaces with double quotes grouping")
    func customArguments() async throws {
        let setup = try Setup()
        try setup.currentPlayset(launchSettings: #""LHT": true, "CustomArgs": "  -limitfps 60 \"--name=Two Words\" -x  ""#)
        #expect(try await setup.command().arguments == [
            "-applaunch", "255710", "-LHT", "-limitfps", "60", "--name=Two Words", "-x",
        ])
    }

    // MARK: Through the game's loader

    @Test("launches the game's Cities_Loader.sh directly, without -applaunch, when the playset asks for it")
    func launchesThroughLoader() async throws {
        let setup = try Setup()
        try setup.fixtures.write("", to: "Steam/steamapps/common/Cities_Skylines/Cities_Loader.sh")
        try setup.currentPlayset(launchSettings: #""UseCitiesExe": true, "NoMods": true"#)
        let command = try await setup.command()
        let install = setup.fixtures.roots.gameInstall
        #expect(command.executable == install.appending(path: "Cities_Loader.sh"))
        #expect(command.arguments == ["-disableMods"])
        #expect(command.workingDirectory == install)
    }

    // MARK: Blockers

    @Test("won't launch while the game is already running")
    func blockedWhileGameRuns() async throws {
        let setup = try Setup(gameRunning: true)
        #expect(await setup.plan() == .blocked(.gameRunning))
    }
}

@Suite("Deep links and command-line options")
struct DeepLinkTests {
    let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())

    /// A playset name is matched ignoring case; an unknown name, even one that tries to leave
    /// the Profiles folder, is named back; a skyve-macos link the app doesn't know is named back
    /// as it arrived, and only another scheme's link gives nothing.
    @Test("routes each skyve-macos:// link to its request, and names back links it doesn't know", arguments: [
        ("skyve-macos://playset/Yo-test", AppRequest?.some(.makeCurrent("Yo-test"))),
        ("skyve-macos://playset/yo-TEST", .makeCurrent("Yo-test")),
        ("skyve-macos://playset/Nope", .unknownPlayset("Nope")),
        ("skyve-macos://playset/..%2FYo", .unknownPlayset("../Yo")),
        ("skyve-macos://launch", .launch),
        ("SKYVE-MACOS://launch/", .launch),
        ("https://playset/Yo", nil),
        ("skyve-macos://playset", .unknownLink("skyve-macos://playset")),
        ("skyve-macos://playset/", .unknownLink("skyve-macos://playset/")),
        ("skyve-macos://subscribe/1", .unknownLink("skyve-macos://subscribe/1")),
        ("skyve-macos://launch/now", .unknownLink("skyve-macos://launch/now")),
        ("skyve-macos:launch", .unknownLink("skyve-macos:launch")),
    ])
    func links(link: String, request: AppRequest?) throws {
        #expect(core.request(from: try #require(URL(string: link))) == request)
    }

    static let commandLineCases: [([String], [AppRequest])] = [
        (["--playset", "Yo-test", "--launch"], [.makeCurrent("Yo-test"), .launch]),
        (["--launch", "--playset=yo"], [.launch, .makeCurrent("Yo")]),
        (["--playset", "Nope"], [.unknownPlayset("Nope")]),
        (["-NSDocumentRevisionsDebugMode", "YES", "-psn_0_12345"], []),
        (["--playset"], []),
        (["--playset", "--launch"], [.launch]),
        (["-noWindow", "-launch", "-profile", "Yo-test"], [.skyveOptions(SkyveOptions(playset: "Yo-test", launches: true, withoutWindow: true))]),
        (["-PROFILE yo-test -LAUNCHnow"], [.skyveOptions(SkyveOptions(playset: "Yo-test", launches: true, withoutWindow: false))]),
        (["-profile", "Yo", "-profile", "yo-test"], [.skyveOptions(SkyveOptions(playset: "Yo-test", launches: false, withoutWindow: false))]),
        (["-profile", "Nope", "-launch", "-noWindow"], [.unknownPlayset("Nope")]),
        (["--launch", "-nowindow"], [.launch, .skyveOptions(SkyveOptions(playset: nil, launches: false, withoutWindow: true))]),
        (["-profile", "-launch"], [.skyveOptions(SkyveOptions(playset: nil, launches: true, withoutWindow: false))]),
    ]

    /// Skyve's own options are cut at each `-` that starts a word and matched by their start,
    /// ignoring case, and run as one request after ours, so `--launch` isn't read twice.
    @Test("--playset <name>, --launch and Skyve's -profile, -launch and -noWindow route to their requests, ignoring what macOS and Xcode add", arguments: commandLineCases)
    func commandLineOptions(arguments: [String], requests: [AppRequest]) {
        #expect(core.requests(fromArguments: arguments) == requests)
    }
}
