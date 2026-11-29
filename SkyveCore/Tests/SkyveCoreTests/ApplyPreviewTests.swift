import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Apply preview")
struct ApplyPreviewTests {
    static let workshop = "/Users/fixture/Library/Application Support/Steam/steamapps/workshop/content/255710"
    static let localMods = "/Users/fixture/Library/Application Support/Colossal Order/Cities_Skylines/Addons/Mods"
    static let errorMod = "\(workshop)/2060000000"
    static let gameSideFiles = GameSideFile.allCases.map(PreviewedFile.gameSide)

    let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())

    // MARK: Current playset

    /// The byte-compatibility proof: on files Skyve wrote for the **Current playset**, applying
    /// it again rewrites nothing. The one exception in the fixtures is SampleErrorMod, subscribed
    /// after the playset was last applied, which the apply would exclude and, as Skyve does,
    /// disable.
    @Test("a mod subscribed after the last apply is excluded and disabled by applying the playset, and nothing else changes")
    func currentPlaysetIsUnchanged() async throws {
        let preview = try #require(await core.applyPreview(ofPlaysetNamed: "Yo"))

        #expect(preview.files.map(\.file) == [.currentPlayset] + [.dlcConfig, .modConfig, .userGameState, .assetConfig].map(PreviewedFile.gameSide))
        for file in preview.files where ![.gameSide(.modConfig), .gameSide(.userGameState)].contains(file.file) {
            #expect(file.write == .unchanged, "\(file.file)")
            #expect(file.changes.isEmpty, "\(file.file): \(file.changes)")
        }
        #expect(preview.file(.gameSide(.modConfig))?.changes == [EntryChange(key: Self.errorMod, before: "included", after: "excluded")])
        #expect(preview.file(.gameSide(.userGameState))?.changes == [EntryChange(key: Self.errorMod, before: "no flag", after: "disabled")])
        #expect(preview.forcedRequiredMods.isEmpty)
    }

    // MARK: Changed playset

    @Test("shows each Game-side file's added, removed and changed entries for a changed playset")
    func changedPlayset() async throws {
        let copy = try TemporaryFixtures()
        try copy.editPlayset("Yo") { playset in
            playset.removeMod("%LOCALAPPDATA%/Addons/Mods/Cupertino")
            playset.setMod("%WORKSHOP%/2810000000", enabled: false)
            playset.removeAsset("%WORKSHOP%/1330000000/Sample Asset 032.crp")
            playset.assets.append(["RelativePath": "%WORKSHOP%/3520000000/sample asset 018.crp", "SteamId": 3520000000])
            playset.excludedDLCs = [369150]
        }

        let preview = try #require(await Self.preview("Yo", in: copy))

        #expect(preview.file(.gameSide(.dlcConfig))?.changes == [EntryChange(key: "369150", before: nil, after: "excluded")])
        #expect(preview.file(.gameSide(.modConfig))?.changes == [
            EntryChange(key: "\(Self.localMods)/Cupertino", before: "included", after: "excluded"),
            EntryChange(key: Self.errorMod, before: "included", after: "excluded"),
        ])
        // In Skyve's order, and Skyve disables SampleErrorMod as it excludes it.
        #expect(preview.file(.gameSide(.userGameState))?.changes == [
            EntryChange(key: "\(Self.localMods)/Cupertino", before: "enabled", after: "disabled"),
            EntryChange(key: Self.errorMod, before: "no flag", after: "disabled"),
            EntryChange(key: "\(Self.workshop)/2810000000", before: "enabled", after: "disabled"),
        ])
        let assetChanges = try #require(preview.file(.gameSide(.assetConfig))?.changes)
        // Phantom exclusions stay where they are, as Skyve keeps them.
        #expect(assetChanges == [
            EntryChange(key: "\(Self.workshop.lowercased())/1330000000/sample asset 032.crp", before: nil, after: "excluded"),
            EntryChange(key: "\(Self.workshop.lowercased())/3520000000/sample asset 018.crp", before: "excluded", after: nil),
        ])
        for file in Self.gameSideFiles {
            #expect(preview.file(file)?.write != .unchanged, "\(file)")
        }
    }

    @Test("forces a Required mod on when the playset leaves it out")
    func forcesRequiredMods() async throws {
        let copy = try TemporaryFixtures()
        try copy.editPlayset("Yo") { playset in
            playset.removeMod("%WORKSHOP%/2040656402")
        }

        let preview = try #require(await Self.preview("Yo", in: copy))
        #expect(preview.forcedRequiredMods == ["\(Self.workshop)/2040656402"])
        #expect(preview.file(.gameSide(.modConfig))?.changes.contains { $0.key.hasSuffix("/2040656402") } == false)
        #expect(preview.file(.gameSide(.userGameState))?.changes.contains { $0.key.hasSuffix("/2040656402") } == false)
    }

    @Test("leaves an unreadable Game-side file out of the preview instead of rebuilding it from empty")
    func unreadableFileIsLeftOut() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("not a settings file", to: "\(FixtureLayout.gameData)/userGameState.cgs")

        let preview = try #require(await Self.preview("Yo", in: copy))
        #expect(preview.file(.gameSide(.userGameState)) == nil)
        #expect(preview.unreadableFiles.map(\.file) == [.userGameState])
        #expect(preview.file(.gameSide(.modConfig)) != nil)
    }

    @Test("doesn't rewrite DlcConfig.xml for the same excluded DLCs in another order")
    func dlcOrderAlone() async throws {
        let copy = try TemporaryFixtures()
        try copy.editPlayset("Yo") { $0.excludedDLCs = [369150, 420610] }
        let first = try #require(await Self.preview("Yo", in: copy)?.file(.gameSide(.dlcConfig)))
        guard case .rewritten(let bytes) = first.write else { Issue.record("expected a rewrite"); return }
        try bytes.write(to: copy.roots.gameData.appending(path: GameSideFile.dlcConfig.relativePath))
        try copy.editPlayset("Yo") { $0.excludedDLCs = [420610, 369150] }

        let second = try #require(await Self.preview("Yo", in: copy)?.file(.gameSide(.dlcConfig)))
        #expect(second.write == .unchanged)
        #expect(second.changes.isEmpty)
    }

    // MARK: Helpers

    static func preview(_ name: String, in copy: TemporaryFixtures) async -> ApplyPreview? {
        await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).applyPreview(ofPlaysetNamed: name)
    }

    /// A Loading Screen Mod settings file in the shape the mod writes: LF line endings and
    /// the serializer's namespaces.
    static func lsmFile(loadUsed: Bool, skipFile: String?) -> String {
        var lines = [
            #"<?xml version="1.0" encoding="utf-8"?>"#,
            #"<LoadingScreenModRevisited xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">"#,
            "  <Language>default</Language>",
            "  <loadEnabled>true</loadEnabled>",
            "  <loadUsed>\(loadUsed)</loadUsed>",
            "  <skipPrefabs>false</skipPrefabs>",
        ]
        if let skipFile { lines.append("  <skipFile>\(skipFile)</skipFile>") }
        lines += ["  <recover>false</recover>", "</LoadingScreenModRevisited>"]
        return lines.joined(separator: "\n")
    }
}

// MARK: - Apply

/// **Apply** on private copies of the fixtures, opened with writes allowed. The committed
/// fixtures are never written.
@Suite("Apply")
struct ApplyTests {
    static let workshop = "/Users/fixture/Library/Application Support/Steam/steamapps/workshop/content/255710"
    /// A modification date no apply would give a file.
    static let oldDate = Date(timeIntervalSince1970: 1_600_000_000)

    // MARK: Byte compatibility

    @Test("applying the Current playset rewrites nothing once it names every installed mod as the files have it")
    func currentPlaysetRewritesNothing() async throws {
        let copy = try Copy()
        try copy.fixtures.editPlayset("Yo") { playset in
            playset.mods.append(["Enabled": false, "RelativePath": "%WORKSHOP%/2060000000", "SteamId": 2060000000])
        }
        let before = try copy.gameDataFiles()

        let outcome = try await copy.core().apply(playsetNamed: "Yo")

        #expect(try copy.gameDataFiles() == before)
        guard case .applied(let preview) = outcome else { Issue.record("not applied: \(outcome)"); return }
        #expect(preview.changesNothing)
    }

    @Test("applying another playset writes exactly the preview's bytes, stamps the playset's LastUsed as Skyve does, and leaves every other file alone")
    func changedPlaysetWritesPreview() async throws {
        let copy = try Copy()
        let before = try copy.gameDataFiles()
        let core = copy.core()
        let preview = try #require(await core.applyPreview(ofPlaysetNamed: "Yo-test"))
        #expect(!preview.changesNothing)

        let outcome = try await core.apply(playsetNamed: "Yo-test", now: Date(timeIntervalSince1970: 1_600_000_000.1234567), timeZone: TimeZone(secondsFromGMT: -7 * 3600)!)

        #expect(outcome == .applied(preview))
        let after = try copy.gameDataFiles()
        for file in preview.files {
            let path = copy.path(file.file.relativePath)
            switch file.write {
            case .rewritten(let bytes):
                #expect(after[path]?.bytes == bytes, "\(file.file)")
                #expect(after[path]?.modified != Self.oldDate, "\(file.file)")
            case .unchanged:
                #expect(after[path] == before[path], "\(file.file)")
            }
        }
        let playset = copy.path("Skyve/Profiles/Yo-test.json")
        let stamped = try #require(after[playset]).bytes
        #expect(String(decoding: stamped, as: UTF8.self).contains(#""LastUsed": "2020-09-13T05:26:40.123457-07:00","#))
        let written = Set(preview.files.map { copy.path($0.file.relativePath) } + [playset])
        #expect(after.filter { !written.contains($0.key) } == before.filter { !written.contains($0.key) })
    }

    @Test("applies the playset's Loading Screen Mod settings, and rewrites nothing when applied again")
    func loadingScreenModSettings() async throws {
        let copy = try Copy()
        try copy.fixtures.write(ApplyPreviewTests.lsmFile(loadUsed: false, skipFile: "/Users/fixture/skip.txt"), to: "\(FixtureLayout.gameData)/LoadingScreenModRevisited.xml")
        let core = copy.core()

        _ = try await core.apply(playsetNamed: "Yo")

        // As Skyve's serializer writes it: its settings first, CRLF, no namespaces.
        let skyve = [
            #"<?xml version="1.0" encoding="utf-8"?>"#, "<LoadingScreenModRevisited>",
            "  <loadEnabled>true</loadEnabled>", "  <loadUsed>true</loadUsed>", "  <skipPrefabs>false</skipPrefabs>", "  <reportDir />",
            "  <Language>default</Language>", "  <recover>false</recover>", "</LoadingScreenModRevisited>",
        ].joined(separator: "\r\n")
        #expect(try copy.contents(of: "LoadingScreenModRevisited.xml") == Data(skyve.utf8))
        try copy.ageGameData()
        let before = try copy.gameDataFiles()
        _ = try await core.apply(playsetNamed: "Yo")
        #expect(try copy.gameDataFiles() == before)
    }

    /// The writer's round trip: every **Game-side file** and `CurrentPlayset` it wrote reads
    /// back as the same state, so applying the same playset again rewrites nothing.
    @Test("applying the same playset twice rewrites nothing the second time")
    func secondApplyRewritesNothing() async throws {
        let copy = try Copy()
        let core = copy.core()
        _ = try await core.apply(playsetNamed: "Yo-test")
        try copy.ageGameData()
        let before = try copy.gameDataFiles()

        let outcome = try await core.apply(playsetNamed: "Yo-test")

        guard case .applied(let preview) = outcome else { Issue.record("not applied: \(outcome)"); return }
        #expect(preview.changesNothing, "\(preview.files.filter { $0.write != .unchanged }.map { "\($0.file): \($0.changes)" })")
        #expect(try copy.gameDataFiles() == before)
        #expect(await core.playsets().currentPlaysetName == "Yo-test")
    }

    /// The goldens: Wine Skyve's own applies, from the snapshot before to the snapshot after.
    /// The apply writes exactly Skyve's bytes, and applying again rewrites nothing.
    @Test("applying a playset writes the same bytes as Wine Skyve", arguments: GoldenApply.all)
    func changedPlaysetMatchesSkyve(golden: GoldenApply) async throws {
        let run = try GoldenRun(before: golden.before)
        let core = run.core()
        let (now, timeZone) = try GoldenRun.lastUsed(of: golden.playset, in: golden.after)
        if golden.createsPlayset {
            try await core.createPlayset(named: golden.playset, from: .empty, now: now, timeZone: timeZone)
        }

        _ = try await core.apply(playsetNamed: golden.playset, now: now, timeZone: timeZone)

        let before = GoldenRun.files(of: golden.before)
        let skyve = GoldenRun.files(of: golden.after)
        #expect(skyve.keys.filter { skyve[$0] != before[$0] }.sorted() == golden.skyveChanged)
        let ours = run.files()
        for file in Set(ours.keys).union(skyve.keys).sorted() {
            if golden.assetOrderFromEarlierApply, file == "Skyve/AssetConfig.xml" {
                let lines = { (data: Data?) in data.map { String(decoding: $0, as: UTF8.self).split(separator: "\r\n").sorted() } }
                #expect(lines(ours[file]) == lines(skyve[file]), "\(file)")
                #expect(ours[file]?.count == skyve[file]?.count, "\(file)")
            } else {
                #expect(ours[file] == skyve[file], "\(file)")
            }
        }
        #expect(await core.applyPreview(ofPlaysetNamed: golden.playset)?.changesNothing == true)
    }

    // MARK: Write gate

    @Test("refuses to apply in Read-only mode and writes or records nothing, even while the game runs")
    func readOnlyModeRefuses() async throws {
        let copy = try Copy()
        let before = try copy.gameDataFiles()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(gameRunning: true))

        await #expect(throws: ApplyFailure.write(.refused(.readOnlyModeOn))) {
            try await core.apply(playsetNamed: "Yo-test")
        }
        #expect(try copy.gameDataFiles() == before)
        #expect(core.pendingApply() == nil)
    }

    @Test("turning Read-only mode on refuses the next apply and tells the coexistence stream; turning it off writes again")
    func readOnlyModeSwitch() async throws {
        let copy = try Copy()
        let core = copy.core()
        let before = try copy.gameDataFiles()
        let updates = core.coexistenceUpdates()

        let turnedOn = Task { await firstElement(of: updates) { $0.readOnlyReason == .readOnlyModeOn } }
        await Task.yield()
        core.setWritePolicy(.refusing)
        #expect(await turnedOn.value != nil)
        await #expect(throws: ApplyFailure.write(.refused(.readOnlyModeOn))) {
            try await core.apply(playsetNamed: "Yo-test")
        }
        #expect(try copy.gameDataFiles() == before)

        let turnedOff = Task { await firstElement(of: updates) { $0.readOnlyReason == nil } }
        await Task.yield()
        core.setWritePolicy(.allowing)
        #expect(await turnedOff.value != nil)
        guard case .applied = try await core.apply(playsetNamed: "Yo-test") else { Issue.record("not applied"); return }
        #expect(try copy.gameDataFiles() != before)
    }

    @Test(
        "refuses the write when Skyve.exe starts during an apply, even with writes allowed",
        arguments: [1, 2]
    )
    func skyveStartingRefuses(readsBeforeSkyve: Int) async throws {
        let copy = try Copy()
        let before = try copy.gameDataFiles()
        let probe = FakeProcessProbe()
        probe.start(skyve: true, afterReads: readsBeforeSkyve)

        await #expect(throws: ApplyFailure.write(.refused(.skyveRunning))) {
            try await copy.core(probe).apply(playsetNamed: "Yo-test")
        }
        #expect(try copy.gameDataFiles() == before)
    }

    @Test(
        "keeps the apply for later when the game starts during it, before any file is replaced",
        arguments: [1, 2]
    )
    func gameStartingMakesPending(readsBeforeGame: Int) async throws {
        let copy = try Copy()
        let before = try copy.gameDataFiles()
        let probe = FakeProcessProbe()
        probe.start(game: true, afterReads: readsBeforeGame)
        let core = copy.core(probe)

        let outcome = try await core.apply(playsetNamed: "Yo-test", now: Self.oldDate)

        #expect(outcome == .pending(PendingApply(playsetName: "Yo-test", recordedAt: Self.oldDate)))
        #expect(try copy.gameDataFiles() == before)
    }

    @Test("writes a symbolically linked Game-side file at its target and keeps the link")
    func symbolicLinkKept() async throws {
        let copy = try Copy()
        let modConfig = copy.roots.gameData.appending(path: "Skyve/ModConfig.xml")
        let target = copy.fixtures.folder.appending(path: "ModConfig-target.xml")
        try FileManager.default.moveItem(at: modConfig, to: target)
        try FileManager.default.createSymbolicLink(at: modConfig, withDestinationURL: target)
        let core = copy.core()
        let bytes = try #require(await core.applyPreview(ofPlaysetNamed: "Yo-test")?.file(.gameSide(.modConfig))?.write.bytes)

        _ = try await core.apply(playsetNamed: "Yo-test")

        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: modConfig.path(percentEncoded: false)) == target.path(percentEncoded: false))
        #expect(try Data(contentsOf: target) == bytes)
    }

    @Test("leaves every original file intact when a write fails")
    func failedWriteLeavesOriginals() async throws {
        let copy = try Copy()
        try copy.fixtures.editPlayset("Yo") { $0.mods.removeAll() }
        let core = copy.core()
        let preview = try #require(await core.applyPreview(ofPlaysetNamed: "Yo"))
        try #require(preview.file(.gameSide(.modConfig))?.write != .unchanged)
        // `userGameState.cgs` sits in the Game data folder itself, so it is staged after the
        // `Skyve/` files and fails, which proves the staged ones are thrown away.
        try #require(preview.file(.gameSide(.userGameState))?.write != .unchanged)
        let before = try copy.gameDataFiles()
        let gameData = copy.roots.gameData.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: gameData)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gameData) }

        await #expect {
            try await core.apply(playsetNamed: "Yo")
        } throws: { error in
            guard case .write(.failed) = error as? ApplyFailure else { return false }
            return true
        }
        #expect(try copy.gameDataFiles() == before)
    }

    // MARK: Pending apply

    @Test("records a Pending apply while the game or Skyve.exe runs, and writes nothing game-side", arguments: [(true, false), (false, true)])
    func pendingWhileRunning(gameRunning: Bool, skyveRunning: Bool) async throws {
        let copy = try Copy()
        let before = try copy.gameDataFiles()
        let core = copy.core(FakeProcessProbe(gameRunning: gameRunning, skyveRunning: skyveRunning))

        let outcome = try await core.apply(playsetNamed: "yo-test", now: Self.oldDate)

        let pending = PendingApply(playsetName: "Yo-test", recordedAt: Self.oldDate)
        #expect(outcome == .pending(pending))
        #expect(core.pendingApply() == pending)
        #expect(try copy.gameDataFiles() == before)
    }

    @Test("runs the Pending apply once both the game and Skyve.exe have quit")
    func pendingRunsAfterQuit() async throws {
        let copy = try Copy()
        let probe = FakeProcessProbe(gameRunning: true, skyveRunning: true)
        let core = copy.core(probe)
        let preview = try #require(await core.applyPreview(ofPlaysetNamed: "Yo-test"))
        _ = try await core.apply(playsetNamed: "Yo-test")

        let updates = await elements(of: core.pendingApplyUpdates()) { update in
            if case .status(let pending?) = update, pending.playsetName == "Yo-test" {
                probe.set(gameRunning: false, skyveRunning: false)
            }
            return update == .status(nil)
        }

        let applied = updates?.compactMap(\.applied).first
        #expect(applied?.pending.playsetName == "Yo-test")
        #expect(applied?.preview == preview)
        #expect(core.pendingApply() == nil)
        #expect(try copy.contents(of: "Skyve/CurrentPlayset") == Data("Yo-test".utf8))
    }

    @Test("runs a Pending apply still recorded when the app starts")
    func pendingRunsAtStart() async throws {
        let copy = try Copy()
        let probe = FakeProcessProbe(gameRunning: true)
        _ = try await copy.core(probe).apply(playsetNamed: "Yo-test")
        probe.set(gameRunning: false, skyveRunning: false)

        let core = copy.core(probe)
        let updates = await elements(of: core.pendingApplyUpdates()) { $0 == .status(nil) }

        #expect(updates?.first?.isPendingStatus == true)
        #expect(updates?.compactMap(\.applied).first?.pending.playsetName == "Yo-test")
        #expect(core.pendingApply() == nil)
        #expect(try copy.contents(of: "Skyve/CurrentPlayset") == Data("Yo-test".utf8))
    }

    @Test("a direct apply clears an earlier Pending apply, so it can't undo it later")
    func directApplyClearsPending() async throws {
        let copy = try Copy()
        let probe = FakeProcessProbe(gameRunning: true)
        let core = copy.core(probe)
        _ = try await core.apply(playsetNamed: "Yo-test")
        probe.set(gameRunning: false, skyveRunning: false)

        _ = try await core.apply(playsetNamed: "Yo")

        #expect(core.pendingApply() == nil)
        #expect(try copy.contents(of: "Skyve/CurrentPlayset") == Data("Yo".utf8))
    }
}

/// A private copy of the fixtures with an app storage folder beside the roots, and every
/// file in the Game data folder given an old modification date, so a rewrite shows.
private struct Copy {
    let fixtures: TemporaryFixtures
    let roots: Roots

    init() throws {
        fixtures = try TemporaryFixtures()
        var roots = fixtures.roots
        roots.appStorage = fixtures.folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        self.roots = roots
        try ageGameData()
    }

    func core(_ probe: FakeProcessProbe = FakeProcessProbe()) -> Core {
        Core.open(roots: roots, processProbe: probe, writePolicy: .allowing)
    }

    /// The key ``gameDataFiles()`` gives a file: its path inside the Game data folder.
    func path(_ relativePath: String) -> String {
        relativePath
    }

    func contents(of relativePath: String) throws -> Data {
        try Data(contentsOf: roots.gameData.appending(path: relativePath))
    }

    func ageGameData() throws {
        for url in try regularFiles() {
            try FileManager.default.setAttributes([.modificationDate: ApplyTests.oldDate], ofItemAtPath: url.path(percentEncoded: false))
        }
    }

    /// Every file under the Game data folder, by path, with its bytes and modification date.
    func gameDataFiles() throws -> [String: FileState] {
        var files: [String: FileState] = [:]
        for url in try regularFiles() {
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey])
            let base = roots.gameData.resolvingSymlinksInPath().path(percentEncoded: false)
            let path = url.resolvingSymlinksInPath().path(percentEncoded: false)
            files[String(path.dropFirst(base.hasSuffix("/") ? base.count : base.count + 1))] = FileState(bytes: try Data(contentsOf: url), modified: values.contentModificationDate)
        }
        return files
    }

    private func regularFiles() throws -> [URL] {
        let enumerator = FileManager.default.enumerator(at: roots.gameData, includingPropertiesForKeys: [.isRegularFileKey])
        var urls: [URL] = []
        while let url = enumerator?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { urls.append(url) }
        }
        return urls
    }
}

private struct FileState: Equatable {
    var bytes: Data
    var modified: Date?
}

private extension FileWrite {
    var bytes: Data? {
        if case .rewritten(let bytes) = self { bytes } else { nil }
    }
}

private extension PendingApplyUpdate {
    var applied: (pending: PendingApply, preview: ApplyPreview)? {
        if case .applied(let pending, let preview) = self { (pending, preview) } else { nil }
    }

    var isPendingStatus: Bool {
        if case .status(.some) = self { true } else { false }
    }
}

/// One of Wine Skyve's applies in the goldens.
struct GoldenApply: Sendable, CustomTestStringConvertible {
    var before: String
    var playset: String
    var after: String
    /// Whether Skyve created the playset, empty, before applying it.
    var createsPlayset = false
    /// The files Skyve changed, so the golden can't pass by changing nothing.
    var skyveChanged: [String]
    /// Whether Skyve's `AssetConfig.xml` order came from places an earlier apply in the same
    /// Skyve session freed in its `HashSet`, which no file records. The entries still match.
    var assetOrderFromEarlierApply = false

    var testDescription: String { "\(before) → \(playset)" }

    static let all = [
        GoldenApply(before: "20-before-apply-yo-test", playset: "Yo-test", after: "21-after-apply-yo-test", skyveChanged: [
            "LoadingScreenModRevisited.xml", "Skyve/AssetConfig.xml", "Skyve/CurrentPlayset", "Skyve/ModConfig.xml",
            "Skyve/Profiles/Yo-test.json", "userGameState.cgs",
        ]),
        GoldenApply(before: "21-after-apply-yo-test", playset: "Yo", after: "22-after-apply-yo", skyveChanged: [
            "Skyve/AssetConfig.xml", "Skyve/CurrentPlayset", "Skyve/ModConfig.xml", "Skyve/Profiles/Yo.json", "userGameState.cgs",
        ]),
        GoldenApply(before: "15-093855", playset: "New Playset", after: "16-093926", createsPlayset: true, skyveChanged: [
            "Skyve/AssetConfig.xml", "Skyve/CurrentPlayset", "Skyve/ModConfig.xml", "Skyve/Profiles/New Playset.json", "userGameState.cgs",
        ], assetOrderFromEarlierApply: true),
    ]
}
