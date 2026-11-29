import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Logs and log bundle")
struct LogsTests {
    static let gameLog = "Logs/Unity/Player.log"
    static let contents = "Steam/steamapps/common/Cities_Skylines/Cities.app/Contents"
    static let companionLog = "\(contents)/Logs/SkyveMod.log"
    static let patchLog = "\(contents)/Logs/SkyveIPatch.log"
    static let modLog = "\(contents)/MoveIt.log"
    static let steamLog = "Steam/logs/workshop_log.txt"
    static let loginUsers = "Steam/config/loginusers.vdf"

    /// Real lines from a game log, with the home path rewritten.
    static let playerLog = """
        Mono path[0] = '/Users/fixture/Library/Application Support/Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/Resources/Data/Managed'
        384,306ms | No props placed: 3210000000.Sample Corner Asset 4_Data  [Core]
         \u{20}
        (Filename: /Users/fixture/buildslave/unity/build/artifacts/generated/common/runtime/DebugBindings.gen.cpp Line: 51)

        System.SystemException: Error running gmcs: Cannot find the specified file
          at Mono.CSharp.CSharpCodeCompiler.CompileFromFileBatch (System.CodeDom.Compiler.CompilerParameters options, System.String[] fileNames) [0x00000] in <filename unknown>:0\u{20}
          at System.Xml.Serialization.XmlSerializer.RunSerializerGeneration (System.Object obj) [0x00000] in <filename unknown>:0\u{20}
        401,796ms | Error with DV NTSC (3:2):0: The id was not found in the localization files.  [Localization - Internal]
        Receiving unhandled NULL exception
        406,544ms | Error with RACEEVENTWORLDINFOPANEL_FREQUENCY_TOOLTIP:0: The id was not found in the localization files.  [Localization - Internal]
        406,557ms | Error with RACEEVENTWORLDINFOPANEL_FREQUENCY_TOOLTIP:0: The id was not found in the localization files.  [Localization - Internal]
        Auth ticket request returned invalid handle [Error]
        NullReferenceException: Object reference not set to an instance of an object
          at MoveIt.MoveItTool.OnToolUpdate () [0x00000] in <filename unknown>:0\u{20}
        NullReferenceException: Object reference not set to an instance of an object
          at MoveIt.MoveItTool.OnToolUpdate () [0x00000] in <filename unknown>:0\u{20}
        405,026ms |  Skyve | [Info]   405,026ms | gap=3,385ms | OnSceneLoaded(Ingame, Additive)
        """

    /// A copy of the fixtures with a game log, the Companion mod's logs, a mod's log and a
    /// Steam log.
    func fixturesWithLogs(playerLog: String = Self.playerLog, extra: String = "") throws -> TemporaryFixtures {
        let copy = try TemporaryFixtures()
        try copy.write(playerLog + extra, to: Self.gameLog)
        try copy.write("[Info] Skyve mod loaded\(extra)", to: Self.companionLog)
        try copy.write("Patching\(extra)", to: Self.patchLog)
        try copy.write("Nudge It loaded\(extra)", to: Self.modLog)
        try copy.write("[2026-11-25 07:14:51] Download item 2060000000 result : OK\(extra)", to: Self.steamLog)
        return copy
    }

    static let loadingScreenReports = "\(FixtureLayout.gameData)/Report/LoadingScreenMod"
    static let newerReport = "Cities Assets Report 2026-11-26 07-00.htm"

    /// ``fixturesWithLogs(playerLog:extra:)`` with app storage, the Compatibility snapshot
    /// imported, and two of Loading Screen Mod's assets reports in the folder its settings name.
    func bundleFixtures(extra: String = "") throws -> ImportedFixtures {
        let fixtures = try ImportedFixtures(copy: fixturesWithLogs(extra: extra))
        try fixtures.core.importCompatibilitySnapshot(now: CompatibilityTests.importDate)
        try fixtures.copy.write(
            #"<LoadingScreenModRevisited><reportDir>C:\Users\someone\AppData\Local\Colossal Order\Cities_Skylines\Report\LoadingScreenMod</reportDir></LoadingScreenModRevisited>"#,
            to: "\(FixtureLayout.gameData)/LoadingScreenModRevisited.xml"
        )
        for (name, seconds) in [("Cities Assets Report 2026-11-25 07-00.htm", 1_795_000_000.0), (Self.newerReport, 1_795_100_000)] {
            let path = "\(Self.loadingScreenReports)/\(name)"
            try fixtures.copy.write("<html>Missing \(name)\(extra)</html>", to: path)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: fixtures.copy.url(path).path(percentEncoded: false))
        }
        return fixtures
    }

    func core(_ roots: Roots, probe: FakeProcessProbe = FakeProcessProbe()) -> Core {
        Core.open(roots: roots, processProbe: probe)
    }

    // MARK: Finding logs

    @Test("finds the game log, the Companion mod's logs, the mods' logs and Steam's Workshop log")
    func findsLogs() async throws {
        let copy = try fixturesWithLogs()
        let logs = await core(copy.roots).logs()

        #expect(logs.files.map(\.kind) == [.game, .companionMod, .companionMod, .mod, .steam])
        #expect(logs.files.map(\.name) == ["Player.log", "SkyveIPatch.log", "SkyveMod.log", "MoveIt.log", "workshop_log.txt"])
        #expect(logs.gameLog?.url.standardizedFileURL == copy.url(Self.gameLog).standardizedFileURL)
    }

    @Test("counts the game log's exceptions and errors, each message once with its count")
    func countsIssues() async throws {
        let copy = try fixturesWithLogs()
        let issues = await core(copy.roots).logs().gameLogIssues

        #expect(issues.filter { $0.kind == .exception }.map(\.message) == [
            "NullReferenceException: Object reference not set to an instance of an object",
            "System.SystemException: Error running gmcs: Cannot find the specified file",
            "Receiving unhandled NULL exception",
        ])
        #expect(issues.first { $0.message.hasPrefix("NullReference") }?.count == 2)
        #expect(issues.first { $0.message.hasPrefix("System.SystemException") }?.stackTrace.count == 2)
        #expect(issues.filter { $0.kind == .error }.map(\.message) == [
            "Error with RACEEVENTWORLDINFOPANEL_FREQUENCY_TOOLTIP:0: The id was not found in the localization files.  [Localization - Internal]",
            "Error with DV NTSC (3:2):0: The id was not found in the localization files.  [Localization - Internal]",
            "Auth ticket request returned invalid handle [Error]",
        ])
        #expect(issues.first { $0.message.hasPrefix("Error with RACE") }?.count == 2)
        #expect(issues.first { $0.message.hasPrefix("Error with RACE") }?.firstLine == 11)
    }

    /// A live log had 3,371 different localization errors, and listing them all froze the window.
    @Test("lists only the most frequent issues of a log with thousands of different errors, and still counts them all")
    func listsAFewOfManyIssues() async throws {
        let errors = (1...3_000).map { "1,000ms | Error with RACE_TEAM_DRIVER[Sponsor \($0)]:0: The id was not found in the localization files." }
        let copy = try fixturesWithLogs(playerLog: (errors + [Self.playerLog]).joined(separator: "\n"))
        let core = core(copy.roots)
        let logs = await core.logs()
        let summary = try String(contentsOf: unzip(await core.logBundle()).appending(path: "Summary.txt"), encoding: .utf8)

        #expect(summary.contains("Game log: 4 exceptions (3 different), 3004 errors (3003 different)"))
        #expect(logs.gameLogIssues.count == Logs.listedIssueLimit)
        #expect(logs.gameLogIssues.prefix(3).allSatisfy { $0.kind == .exception })
        #expect(logs.exceptionCount == 4)
        #expect(logs.errorCount == 3_004)
        #expect(logs.distinctErrorCount == 3_003)
        #expect(logs.unlistedIssueCount == 3_006 - Logs.listedIssueLimit)
    }

    // MARK: Bundle

    /// Unzips a bundle with the system's `unzip` into a new folder, so the zip is checked by a
    /// reader that isn't ours.
    func unzip(_ bundle: LogBundle) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skyve-bundle-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appending(path: bundle.fileName)
        try bundle.data.write(to: zip)
        for arguments in [["-tq", zip.path(percentEncoded: false)], ["-q", zip.path(percentEncoded: false), "-d", folder.appending(path: "out").path(percentEncoded: false)]] {
            let unzip = Process()
            unzip.executableURL = URL(filePath: "/usr/bin/unzip")
            unzip.arguments = arguments
            unzip.standardOutput = FileHandle.nullDevice
            try unzip.run()
            unzip.waitUntilExit()
            try #require(unzip.terminationStatus == 0, "unzip \(arguments[0]) failed")
        }
        try FileManager.default.removeItem(at: zip)
        return folder.appending(path: "out", directoryHint: .isDirectory)
    }

    @Test("bundles every log, this app's own, Skyve's simplified game log, errors, compatibility report and log playset, and Loading Screen Mod's latest report into a zip that unzip accepts")
    func bundlesLogs() async throws {
        let fixtures = try bundleFixtures()
        let core = fixtures.core
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        // The fixtures' core refuses every write, and the refusal goes in the app's log.
        _ = try? await core.apply(playsetNamed: "Yo", now: now)
        core.recordLaunchFailure("Steam.app has no steam_osx", now: now)
        let bundle = await core.logBundle(now: now)
        let out = try unzip(bundle)
        defer { try? FileManager.default.removeItem(at: out.deletingLastPathComponent()) }
        func text(_ name: String) throws -> String { try String(contentsOf: out.appending(path: name), encoding: .utf8) }

        #expect(bundle.fileName.hasPrefix("skyve-macos-logs-") && bundle.fileName.hasSuffix(".zip"))
        #expect(bundle.entryNames == [
            "Summary.txt", "log_simple.txt", "log_errors.txt", "Game/Player.log", "Companion mod/SkyveIPatch.log", "Companion mod/SkyveMod.log",
            "Mods/MoveIt.log", "Steam/workshop_log.txt", "skyve-macos/skyve-macos.log",
            "Skyve/CompatibilityReport.json", "Skyve/LogProfile.json", "Loading Screen Mod/\(Self.newerReport)",
        ])
        let summary = try text("Summary.txt")
        #expect(summary.contains("Current playset: Yo"))
        #expect(summary.contains("Game log: 4 exceptions (3 different), 4 errors (3 different)"))
        #expect(summary.contains("Skyve.exe running: no"))
        #expect(summary.contains("Loading Screen Mod report: \(Self.newerReport)"))
        #expect(try text("Game/Player.log").contains("Receiving unhandled NULL exception"))

        // Skyve drops the harmless lines with the blank line after each, and writes CRLF.
        let simple = try text("log_simple.txt")
        #expect(!simple.contains("DebugBindings.gen.cpp"))
        #expect(simple.hasPrefix("Mono path[0] = '~/Library/Application Support/Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/Resources/Data/Managed'\r\n384,306ms | No props placed"))
        #expect(simple.contains("\r\n  \r\nSystem.SystemException: Error running gmcs"))
        // Each trace and each [Error] line, titled by the timestamped line before it, as Skyve's LogTrace.
        let errors = try text("log_errors.txt").components(separatedBy: "\r\n" + String(repeating: "*", count: 45) + "\r\n")
        #expect(errors.count == 4)
        #expect(errors.first == [
            "Error @@384,306ms\t-\tNo props placed: 3210000000.Sample Corner Asset 4_Data  [Core]",
            "",
            "\tSystem.SystemException: Error running gmcs: Cannot find the specified file",
            // The blank line between it and its title, nearest line first, as Skyve lists them.
            "\t",
            "\tat Mono.CSharp.CSharpCodeCompiler.CompileFromFileBatch (System.CodeDom.Compiler.CompilerParameters options, System.String[] fileNames)",
            "\tat System.Xml.Serialization.XmlSerializer.RunSerializerGeneration (System.Object obj)",
        ].joined(separator: "\r\n"))
        #expect(errors.contains("Error @@406,557ms\t-\tError with RACEEVENTWORLDINFOPANEL_FREQUENCY_TOOLTIP:0: The id was not found in the localization files.  [Localization - Internal]\r\n\r\n\tAuth ticket request returned invalid handle [Error]"))

        let appLog = try text("skyve-macos/skyve-macos.log")
        #expect(appLog.contains("Apply: playset \"Yo\" not applied: "))
        #expect(appLog.contains("Launch: failed: Steam.app has no steam_osx"))

        // What the game loads now, as Skyve gathers its temporary LogProfile playset.
        let playset = try text("Skyve/LogProfile.json")
        #expect(playset.hasPrefix("{\r\n  \"Name\": \"LogProfile\",\r\n  \"Temporary\": true,\r\n"))
        let gathered = try #require(JSONSerialization.jsonObject(with: Data(playset.utf8)) as? [String: Any])
        let library = await core.library()
        #expect((gathered["Mods"] as? [Any])?.count == library.packages.count { $0.mod != nil && $0.modState?.isIncluded == true })

        // The report of what the game loads now, warning level and up only.
        let report = await core.compatibilityReport(scope: .installed)
        let bundled = try #require(JSONSerialization.jsonObject(with: Data(text("Skyve/CompatibilityReport.json").utf8)) as? [String: Any])
        let items = try #require(bundled["items"] as? [[String: Any]])
        try #require(!items.isEmpty)
        #expect(items.count == report.items.count { $0.severity >= .warning })
        #expect(items.allSatisfy { ["Warning", "Action required"].contains($0["severity"] as? String) })
        #expect(report.items.contains { $0.severity < .warning })

        #expect(try text("Loading Screen Mod/\(Self.newerReport)") == "<html>Missing \(Self.newerReport)</html>")
    }

    @Test("leaves no home path, username, Steam id or Steam account id in any file of the bundle")
    func bundleHasNoPersonalData() async throws {
        let username = NSUserName()
        let account = "52079950"
        let leaks = """

            Loading /Users/\(username)/Library/Application Support/Colossal Order/x.crp
            loading /users/\(username.lowercased())/library/application support/steam/y.crp
            Z:\\Users\\\(username)\\Library\\Application Support\\Steam\\Skyve.exe
            user \(username) signed in as 76561198012345678 [U:1:\(account)] userdata/\(account)/config
            account \(account) pdx_account_id
            """
        let fixtures = try bundleFixtures(extra: leaks)
        let copy = fixtures.copy
        fixtures.core.recordLaunchFailure(leaks, now: .now)
        try copy.write("""
            "users"
            {
            \t"76561198012345678"
            \t{
            \t\t"AccountName"\t\t"someone"
            \t}
            }
            """, to: Self.loginUsers)

        let bundle = await core(fixtures.roots).logBundle(now: .now)
        let out = try unzip(bundle)
        defer { try? FileManager.default.removeItem(at: out.deletingLastPathComponent()) }

        #expect(bundle.entryNames.contains("skyve-macos/skyve-macos.log"))
        #expect(bundle.entryNames.contains("Loading Screen Mod/\(Self.newerReport)"))
        let scanner = LeakScanner(currentUsername: username, knownSteamAccounts: [account])
        let found = try scanner.scan(folder: out)
        #expect(found == [])
        #expect(bundle.entryNames.allSatisfy { scanner.leaks(in: Data($0.utf8), file: "entry name").isEmpty })
        let gameLog = try String(contentsOf: out.appending(path: "Game/Player.log"), encoding: .utf8)
        #expect(gameLog.contains("~/Library/Application Support/Colossal Order/x.crp"))
    }

    // MARK: Saving

    func isInsideRoot(_ error: ExportFailure) -> Bool {
        if case .insideRoot = error { true } else { false }
    }

    @Test("saves the bundle outside the roots, and refuses every place inside one without writing there")
    func destination() async throws {
        let copy = try fixturesWithLogs()
        let core = core(copy.roots)
        let bundle = await core.logBundle(now: .now)
        for inside in ["GameData/bundle.zip", "Steam/steamapps/common/Cities_Skylines/bundle.zip", "Logs/Unity/bundle.zip", "CrossOver/Bottles/bundle.zip"] {
            let error = #expect(throws: ExportFailure.self, "\(inside)") { try core.saveLogBundle(bundle, to: copy.url(inside)) }
            #expect(error.map(isInsideRoot) == true)
            #expect(!FileManager.default.fileExists(atPath: copy.url(inside).path(percentEncoded: false)))
        }

        try FileManager.default.createDirectory(at: copy.url("Desktop"), withIntermediateDirectories: true)
        try core.saveLogBundle(bundle, to: copy.url("Desktop/bundle.zip"))
        #expect(try Data(contentsOf: copy.url("Desktop/bundle.zip")) == bundle.data)
    }

    @Test("refuses a destination that reaches a root through a symbolic link, another case or another Unicode form")
    func destinationThroughLink() async throws {
        let copy = try fixturesWithLogs()
        try FileManager.default.createSymbolicLink(at: copy.url("Link"), withDestinationURL: copy.url("GameData"))
        try copy.write("x", to: "GameData/Caf\u{E9}/keep.txt")
        let core = core(copy.roots)
        let bundle = await core.logBundle(now: .now)

        for path in ["Link/bundle.zip", "gamedata/bundle.zip", "GameData/Cafe\u{301}/bundle.zip"] {
            #expect(throws: ExportFailure.self, "\(path)") { try core.saveLogBundle(bundle, to: copy.url(path)) }
        }
    }

    @Test("Save Log Bundle… builds the bundle and saves it where the player chose, as the same redacted zip")
    func saveAction() async throws {
        let copy = try fixturesWithLogs()
        let core = core(copy.roots)
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        try FileManager.default.createDirectory(at: copy.url("Desktop"), withIntermediateDirectories: true)

        try await core.saveLogBundle(to: copy.url("Desktop/logs.zip"), now: now)

        let bundle = await core.logBundle(now: now)
        #expect(try Data(contentsOf: copy.url("Desktop/logs.zip")) == bundle.data)
        let out = try unzip(bundle)
        defer { try? FileManager.default.removeItem(at: out.deletingLastPathComponent()) }
        #expect(try LeakScanner(currentUsername: NSUserName(), knownSteamAccounts: []).scan(folder: out) == [])
    }

    // MARK: Opening a log

    /// A new temporary folder for files the player opens, outside every root.
    func openedFilesFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "skyve-opened-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("splits a log into crashes, stack traces, errors and warnings as Skyve's viewer does, without its noise")
    func readsTraces() async throws {
        let folder = try openedFilesFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appending(path: "Player.log")
        try """
            Mono path[0] = 'x'
            10,000ms | Simulation error  [Core]
            System.NullReferenceException: Object reference not set to an instance of an object
              at MoveIt.MoveItTool.OnToolUpdate () [0x00000] in <filename unknown>:0\u{20}
              at ColossalFramework.SingletonLite`1[T].Update () [0x00012] in <filename unknown>:0\u{20}
            (Filename:  Line: 51)

            20,500ms | Tree.crp failed to load [Warning]
            Fallback handler could not load library [Warning]
            Mod settings saved
            Debug trace
            System.Environment.get_StackTrace()
              at Foo.Bar ()
            30,000ms | Game stopped responding
            Crash!!!
              at Unity.Crash ()
            Network error [Error]
            """.write(to: log, atomically: true, encoding: .utf8)

        let opened = try await core(FixtureLayout.roots(in: FixtureLayout.committedFolder)).logTraces(in: log)

        #expect(opened.logs == ["Player.log"])
        #expect(opened.traces == [
            LogTrace(log: "Player.log", kind: .exception, title: "Simulation error  [Core]", timestamp: "10,000ms", trace: [
                "System.NullReferenceException: Object reference not set to an instance of an object",
                "at MoveIt.MoveItTool.OnToolUpdate ()",
                "at ColossalFramework.SingletonLite`1[T].Update ()",
            ]),
            LogTrace(log: "Player.log", kind: .warning, title: "Tree.crp failed to load [Warning]", timestamp: "20,500ms", trace: []),
            LogTrace(log: "Player.log", kind: .crash, title: "Game stopped responding", timestamp: "30,000ms", trace: ["Crash!!!", "at Unity.Crash ()"]),
            LogTrace(log: "Player.log", kind: .error, title: "Network error [Error]", timestamp: nil, trace: []),
        ])
    }

    @Test("reads every .log and Skyve's log.txt in a zip, from this app's log bundle and a deflated zip, keeping a late crash in a long log")
    func readsZips() async throws {
        let folder = try openedFilesFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = try fixturesWithLogs()
        let core = core(copy.roots)
        let bundle = folder.appending(path: "bundle.zip")
        try await core.saveLogBundle(to: bundle)
        let warnings = (1...LogTraces.listedTraceLimit + 200).map { "1,000ms | Tree \($0).crp failed to load [Warning]" }
        try (warnings + ["2,000ms | Game stopped responding", "Crash!!!", "  at Unity.Crash ()"]).joined(separator: "\n")
            .write(to: folder.appending(path: "log.txt"), atomically: true, encoding: .utf8)
        try "1,000ms | Mod failed [Error]".write(to: folder.appending(path: "log_simple.txt"), atomically: true, encoding: .utf8)
        let zip = Process()
        zip.executableURL = URL(filePath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.arguments = ["-q", "deflated.zip", "log.txt", "log_simple.txt"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)

        let fromBundle = try await core.logTraces(in: bundle)
        let deflated = try await core.logTraces(in: folder.appending(path: "deflated.zip"))

        #expect(fromBundle.logs == ["Game/Player.log", "Companion mod/SkyveIPatch.log", "Companion mod/SkyveMod.log", "Mods/MoveIt.log"])
        #expect(fromBundle.traces.contains { $0.log == "Game/Player.log" && $0.kind == .exception && $0.trace.contains("at MoveIt.MoveItTool.OnToolUpdate ()") })
        #expect(deflated.logs == ["log.txt"])
        #expect(deflated.traceCount == warnings.count + 1)
        #expect(deflated.traces.count == LogTraces.listedTraceLimit)
        #expect(deflated.traces.last?.kind == .crash)
        #expect(deflated.traces.first?.title == "Tree 1.crp failed to load [Warning]")
    }

    enum OpenedFile: String, CaseIterable, Sendable {
        case emptyLog, emptyZip, garbageZip, truncatedZip, corruptedEntry
    }

    @Test("opens an empty log or zip as one with no traces, and refuses a damaged zip", arguments: OpenedFile.allCases)
    func toleratesDamage(_ file: OpenedFile) async throws {
        let folder = try openedFilesFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = try fixturesWithLogs()
        let core = core(copy.roots)
        let bundle = await core.logBundle(now: .now).data
        var corrupted = bundle
        // The summary comes first and quotes the game log, so the last copy is the game log's.
        let gameLogStart = try #require(corrupted.range(of: Data("Receiving unhandled".utf8), options: .backwards)).lowerBound
        corrupted[gameLogStart] ^= 0xFF

        let (name, bytes, expected): (String, Data, LogTraceFailure?) = switch file {
        case .emptyLog: ("Player.log", Data(), nil)
        case .emptyZip: ("empty.zip", Data([0x50, 0x4B, 0x05, 0x06] + Array(repeating: 0, count: 18)), nil)
        case .garbageZip: ("garbage.zip", Data((0..<4096).map { UInt8(truncatingIfNeeded: $0 &* 31) }), .damagedZip)
        case .truncatedZip: ("truncated.zip", bundle.prefix(bundle.count - 30), .damagedZip)
        case .corruptedEntry: ("corrupted.zip", corrupted, .damagedZip)
        }
        let url = folder.appending(path: name)
        try bytes.write(to: url)

        do {
            let opened = try await core.logTraces(in: url)
            #expect(expected == nil)
            #expect(opened.traces == [])
            #expect(opened.traceCount == 0)
        } catch {
            #expect(error == expected)
        }
    }

    // MARK: Read-only

    @Test("changes nothing under the roots while finding logs, bundling them, saving the bundle elsewhere and opening logs")
    func changesNothing() async throws {
        let copy = try fixturesWithLogs()
        let elsewhere = FileManager.default.temporaryDirectory.appending(path: "skyve-save-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: elsewhere) }
        let before = try FolderSnapshot(copy.folder)
        let core = core(copy.roots)

        _ = await core.logs()
        let bundle = await core.logBundle(now: .now)
        try core.saveLogBundle(bundle, to: elsewhere)
        _ = try? core.saveLogBundle(bundle, to: copy.url("GameData/bundle.zip"))
        _ = try await core.logTraces(in: copy.url(Self.gameLog))
        _ = try await core.logTraces(in: elsewhere)

        #expect(try FolderSnapshot(copy.folder) == before)
    }

    @Test("takes Steam's signed-in account and profile names and STEAM_0 ids out of the bundle")
    func steamNames() async throws {
        let copy = try fixturesWithLogs(extra: "\nLogged in as SomeAccount (Some Persona) STEAM_0:1:26039975")
        try copy.write("""
            "users"
            {
            \t"76561198012345678"
            \t{
            \t\t"AccountName"\t\t"SomeAccount"
            \t\t"PersonaName"\t\t"Some Persona"
            \t}
            }
            """, to: Self.loginUsers)

        let out = try unzip(await core(copy.roots).logBundle(now: .now))
        defer { try? FileManager.default.removeItem(at: out.deletingLastPathComponent()) }

        let gameLog = try String(contentsOf: out.appending(path: "Game/Player.log"), encoding: .utf8)
        #expect(gameLog.contains("Logged in as user (user) STEAM_0:0:0"))
    }
}
