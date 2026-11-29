import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Playsets")
struct PlaysetsTests {
    let roots = FixtureLayout.roots(in: FixtureLayout.committedFolder)

    func playsets(in roots: Roots) async -> Playsets {
        await Core.open(roots: roots, processProbe: FakeProcessProbe()).playsets()
    }

    // MARK: Listing

    @Test("lists playsets in Skyve's orders, favourites first, and finds them by name", arguments: [
        (PlaysetOrder.name, ["Gamma", "Alpha", "Beta"]),
        (.lastUsed, ["Gamma", "Beta", "Alpha"]),
        (.usage, ["Gamma", "Beta", "Alpha"]),
        (.color, ["Gamma", "Alpha", "Beta"]),
    ])
    func listsPlaysetsInOrder(order: PlaysetOrder, expected: [String]) async throws {
        let fixtures = try TemporaryFixtures()
        let core = Core.open(roots: fixtures.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for (offset, name) in ["Alpha", "Beta", "Gamma"].enumerated() {
            try await core.createPlayset(named: name, from: .empty, now: start + Double(offset) * 60)
        }
        _ = try await core.editPlayset(named: "Alpha", [.setUsage(.cityBuilding), .setColor(PlaysetColor(red: 200, green: 30, blue: 30))])
        _ = try await core.editPlayset(named: "Beta", [.setUsage(.themeMaking), .setColor(PlaysetColor(red: 30, green: 30, blue: 200))])
        _ = try await core.editPlayset(named: "Gamma", [.setUsage(.assetCreation), .setFavorite(true)])

        let playsets = await core.playsets()
        #expect(playsets.listed(in: order).map(\.name).filter(expected.contains) == expected)
        #expect(playsets.listed(in: order, matching: " ALP ").map(\.name) == ["Alpha"])
    }

    @Test("finds the Current playset by name ignoring case, as Skyve does, and in a hand-edited CurrentPlayset", arguments: [
        "yo-TEST",
        "\u{FEFF}Yo-test\r\n",
    ])
    func findsCurrentPlayset(currentPlaysetFile: String) async throws {
        let copy = try FixtureCopy()
        try copy.write(currentPlaysetFile, to: "GameData/Skyve/CurrentPlayset")
        #expect(await playsets(in: copy.roots).current?.name == "Yo-test")
    }

    @Test("keeps listing the other playsets when one playset file is malformed, naming that file")
    func malformedPlaysetIsReported() async throws {
        let copy = try FixtureCopy()
        try copy.write(#"{"Name": "Broken", "Mods": ["#, to: "GameData/Skyve/Profiles/Broken.json")
        let playsets = await playsets(in: copy.roots)
        #expect(playsets.playsets.map(\.name) == ["Yo", "Yo-test"])
        #expect(playsets.problems.map(\.file.lastPathComponent) == ["Broken.json"])
    }

    // MARK: Contents

    // MARK: Missing packages

    @Test("marks a playset entry whose package isn't installed as missing, and the rest as installed")
    func missingEntries() async throws {
        let yo = try #require(await playsets(in: FixtureLayout.roots(in: FixtureLayout.committedFolder)).current)

        #expect(yo.assets.filter(\.isMissing).map(\.workshopID) == [1120000000])
        #expect(yo.mods.filter(\.isMissing).map(\.relativePath) == ["%WORKSHOP%//2810000000"])
        #expect(yo.mods.first { $0.relativePath == "%WORKSHOP%/2810000000" }?.isMissing == false)
        #expect(yo.mods.first { $0.relativePath == "%LOCALAPPDATA%/Addons/Mods/Cupertino" }?.isMissing == false)
        // The doubled-separator duplicate's package is installed, so only the asset's can be subscribed to.
        let library = await Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe()).library()
        #expect(yo.missingWorkshopIDs(in: library) == [1120000000])
    }

    // MARK: Local entries

    @Test("matches local asset entries to their packages, loose or in a folder, and marks the rest missing")
    func localAssetsMatchTheirPackages() async throws {
        let copy = try TemporaryFixtures()
        try copy.write("placeholder", to: "\(FixtureLayout.gameData)/Addons/Assets/Park Bench/Park Bench.crp")
        try copy.write("placeholder", to: "\(FixtureLayout.gameData)/Addons/Assets/Lamp.crp")
        try copy.editPlayset("Yo") { playset in
            playset.assets += [
                "%LOCALAPPDATA%/Addons/Assets/Park Bench/Park Bench.crp",
                "%LOCALAPPDATA%/Addons/Assets/lamp.CRP",
                "%LOCALAPPDATA%/Addons/Assets/Gone.crp",
            ].map { ["RelativePath": $0] }
        }

        let library = await Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).library()
        let local = library.packages.filter { $0.source == .localAssets }
        let bench = try #require(local.first { $0.relativePath == "Park Bench" })
        let lamp = try #require(local.first { $0.relativePath == "Lamp.crp" })
        let yo = try #require(await playsets(in: copy.roots).current)
        let entries = yo.assets.filter { $0.relativePath.hasPrefix("%LOCALAPPDATA%") }

        #expect(entries.map(\.package) == [bench.id, lamp.id, nil])
        #expect(entries.map(\.isMissing) == [false, false, true])
    }

    // MARK: Playsets of a package

    // MARK: Round trip

    @Test("re-serialises a Skyve-written playset to the exact same bytes")
    func roundTripsSkyveWrittenPlayset() async throws {
        let yo = try #require(await playsets(in: roots).playsets.first { $0.name == "Yo" })
        #expect(yo.roundTrip == .identical)
    }

    @Test("keeps unknown fields when re-serialising a playset")
    func roundTripKeepsUnknownFields() async throws {
        let copy = try FixtureCopy()
        try copy.replace(
            "\"Public\": false\r\n}",
            with: "\"Public\": false,\r\n  \"FutureField\": {\r\n    \"Nested\": [\r\n      1.50,\r\n      \"a \\\"quoted\\\" \\u00e9\"\r\n    ],\r\n    \"Empty\": {}\r\n  }\r\n}",
            in: "GameData/Skyve/Profiles/Yo.json"
        )
        let yo = try #require(await playsets(in: copy.roots).playsets.first { $0.name == "Yo" })
        #expect(yo.roundTrip == .identical)
    }

    @Test("reports where a playset that Skyve did not write would change when re-serialised")
    func roundTripReportsForeignFormatting() async throws {
        // The real Yo-test.json was edited outside Skyve: one line ends in a bare LF.
        let yoTest = try #require(await playsets(in: roots).playsets.first { $0.name == "Yo-test" })
        let bytes = try Data(contentsOf: yoTest.file)
        let bareLF = try #require(bytes.indices.first { bytes[$0] == 0x0A && bytes[$0 - 1] != 0x0D })
        #expect(yoTest.roundTrip == .differs(atByteOffset: bareLF))
    }

    @Test("re-serialises a playset edited outside Skyve to the same bytes once its line endings are Skyve's")
    func roundTripsForeignPlaysetOnceNormalised() async throws {
        let copy = try FixtureCopy()
        let file = "GameData/Skyve/Profiles/Yo-test.json"
        try copy.normaliseLineEndings(of: file)
        let yoTest = try #require(await playsets(in: copy.roots).playsets.first { $0.name == "Yo-test" })
        #expect(yoTest.roundTrip == .identical)
    }

    // MARK: Wine Skyve's saved playset

    /// Skyve under Wine opens its own saved playset, or its unsaved temporary one when it has
    /// none, so the notice shows whenever that differs from `CurrentPlayset`.
    @Test("gives a notice naming the bottle exactly when Wine Skyve's saved playset differs from CurrentPlayset", arguments: [
        ("Yo", "Yo"), ("Yo-test", "Yo"), ("Yo", nil), (nil, "Yo"), (nil, nil),
    ] as [(String?, String?)])
    func wineSkyveNotice(wineSkyvePlayset: String?, currentPlayset: String?) async throws {
        let copy = try FixtureCopy()
        let profile = wineSkyvePlayset.map { "\"\($0)\"" } ?? "null"
        try copy.replace(#""CurrentProfile": "Yo""#, with: #""CurrentProfile": \#(profile)"#, in: FixtureCopy.sessionSettings)
        if currentPlayset == nil { try copy.remove("GameData/Skyve/CurrentPlayset") }

        let notices = await playsets(in: copy.roots).notices
        if wineSkyvePlayset == currentPlayset {
            #expect(notices.isEmpty)
        } else {
            #expect(notices == [.wineSkyveCurrentPlaysetDiffers(bottle: "Skyve", wineSkyvePlayset: wineSkyvePlayset, currentPlayset: currentPlayset)])
        }
    }

    @Test("treats a missing bottles folder as normal")
    func missingBottlesIsNormal() async {
        var noBottles = roots
        noBottles.crossOverBottles = nil
        let playsets = await playsets(in: noBottles)
        #expect(playsets.notices.isEmpty)
        #expect(playsets.problems.isEmpty)

        noBottles.crossOverBottles = FixtureLayout.committedFolder.appending(path: "NoSuchFolder", directoryHint: .isDirectory)
        #expect(await self.playsets(in: noBottles).problems.isEmpty)
    }
}

/// A throwaway copy of the committed fixtures in a new temporary folder. Tests that change a
/// fixture file change it here, never in the committed fixtures or the live folders.
private final class FixtureCopy {
    static let sessionSettings = "CrossOver/Bottles/Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1/SessionSettings.json"

    let folder: URL
    let roots: Roots

    init() throws {
        let parent = FileManager.default.temporaryDirectory
            .appending(path: "skyve-playsets-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        folder = parent.appending(path: "Fixtures", directoryHint: .isDirectory)
        try FileManager.default.copyItem(at: FixtureLayout.committedFolder, to: folder)
        roots = FixtureLayout.roots(in: folder)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    func write(_ text: String, to path: String) throws {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func remove(_ path: String) throws {
        try FileManager.default.removeItem(at: folder.appending(path: path))
    }

    /// Replaces exactly one occurrence of `old` in a file's UTF-8 text.
    func replace(_ old: String, with new: String, in path: String) throws {
        let url = folder.appending(path: path)
        let text = try String(contentsOf: url, encoding: .utf8)
        try #require(text.ranges(of: old).count == 1, "expected one \(old) in \(path)")
        try Data(text.replacing(old, with: new).utf8).write(to: url)
    }

    /// Rewrites every line ending as CRLF and drops a trailing newline, as Newtonsoft writes.
    func normaliseLineEndings(of path: String) throws {
        let url = folder.appending(path: path)
        var bytes: [UInt8] = []
        for byte in try Data(contentsOf: url) {
            if byte == 0x0A, bytes.last != 0x0D { bytes.append(0x0D) }
            bytes.append(byte)
        }
        while bytes.suffix(2) == [0x0D, 0x0A] { bytes.removeLast(2) }
        try Data(bytes).write(to: url)
    }
}

// MARK: - Editing

/// Creating, duplicating, renaming, deleting and editing **Playsets**, on a temporary copy of
/// the fixtures with writes allowed.
@Suite("Playset editing")
struct PlaysetEditingTests {
    static let profiles = "Skyve/Profiles"
    static let errorMod = Package.ID.workshop(2060000000)
    static let transferMod = Package.ID.workshop(2810000000)
    static let sampleHouses = Package.ID.workshop(3520000000)

    // MARK: Create

    @Test("creates a playset from the Game-side files that applies without changing what the game loads")
    func createsPlaysetFromGameSideFiles() async throws {
        let copy = try EditingCopy()
        let core = copy.core()
        try await core.createPlayset(named: "Snapshot", from: .gameSideFiles)

        let playset = try #require(await copy.playset("Snapshot"))
        #expect(!playset.mods.isEmpty)
        #expect(playset.mods.allSatisfy { !$0.isMissing })
        #expect(playset.assets.allSatisfy { !$0.isMissing })
        #expect(playset.mods.allSatisfy { $0.relativePath.hasPrefix("%") })
        let preview = try #require(await core.applyPreview(ofPlaysetNamed: "Snapshot"))
        #expect(preview.files.filter { $0.file != .currentPlayset }.allSatisfy { $0.write == .unchanged })
    }

    @Test("refuses to create, duplicate or rename onto a taken name, compared ignoring case, even an unreadable playset's, and writes nothing")
    func refusesTakenName() async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write("{ not json", to: "GameData/\(Self.profiles)/Broken.json")
        let core = copy.core()
        let before = try copy.files()

        await #expect(throws: PlaysetEditFailure.nameTaken("yo")) { try await core.createPlayset(named: "yo", from: .empty) }
        await #expect(throws: PlaysetEditFailure.nameTaken("BROKEN")) { try await core.createPlayset(named: "BROKEN", from: .empty) }
        await #expect(throws: PlaysetEditFailure.nameTaken("YO-TEST")) { try await core.duplicatePlayset(named: "Yo", as: "YO-TEST") }
        await #expect(throws: PlaysetEditFailure.nameTaken("yo")) { try await core.renamePlayset(named: "Yo-test", to: "yo") }
        await #expect(throws: PlaysetEditFailure.nameTaken("YO-TEST")) { try await core.renamePlayset(named: "Yo-test", to: "YO-TEST") }
        #expect(try copy.files() == before)
    }

    @Test("refuses a playset name that can't be a file name", arguments: ["", "  ", "a/b", "a:b", ".hidden", "tab\there"])
    func createRefusesInvalidName(name: String) async throws {
        let copy = try EditingCopy()
        await #expect(throws: PlaysetEditFailure.invalidName(name)) { try await copy.core().createPlayset(named: name, from: .empty) }
    }

    // MARK: Duplicate

    // MARK: Rename

    @Test("renaming moves the file with its bytes, even one Skyve didn't format, and keeps the Current playset current")
    func renamesPlayset() async throws {
        let copy = try EditingCopy()
        let foreign = try copy.bytes(of: "Yo-test")
        try await copy.core().renamePlayset(named: "Yo-test", to: "Testing")
        #expect(await copy.playset("Yo-test") == nil)
        #expect(try copy.bytes(of: "Testing") == foreign)

        try await copy.core().renamePlayset(named: "Yo", to: "Main")

        let playsets = await copy.playsets()
        #expect(playsets.currentPlaysetName == "Main")
        #expect(playsets.current?.name == "Main")
        #expect(try copy.fixtures.read("GameData/Skyve/CurrentPlayset") == "Main")
    }

    @Test("when Skyve.exe starts during a rename of the Current playset, nothing is renamed or rewritten", arguments: [1, 2])
    func renameStoppedBySkyveChangesNothing(readsBeforeSkyve: Int) async throws {
        let copy = try EditingCopy()
        let probe = FakeProcessProbe()
        let before = try copy.files()
        probe.start(skyve: true, afterReads: readsBeforeSkyve)
        await #expect(throws: PlaysetEditFailure.write(.refused(.skyveRunning))) {
            try await copy.core(probe).renamePlayset(named: "Yo", to: "Main")
        }
        #expect(try copy.files() == before)
    }

    @Test("renaming strips the characters a file name can't hold, as Skyve does, and returns the name the playset got")
    func renameStripsIllegalCharacters() async throws {
        let copy = try EditingCopy()
        let renamed = try await copy.core().renamePlayset(named: "Yo-test", to: #"Big: "City" <2>?*"#)
        #expect(renamed == "Big 'City' 2 ")
        #expect(await copy.playset(renamed) != nil)
        #expect(await copy.playset("Yo-test") == nil)
        #expect(try await copy.core().renamePlayset(named: renamed, to: renamed + "?") == renamed)
    }

    // MARK: Delete

    @Test("deletes a playset by moving its file to the Trash")
    func deletesPlayset() async throws {
        let copy = try EditingCopy()
        let bytes = try copy.bytes(of: "Yo-test")
        let trash = try FakeTrash()
        let trashed = try await copy.core().deletePlayset(named: "Yo-test", trash: trash)

        #expect(await copy.playset("Yo-test") == nil)
        #expect(try Data(contentsOf: trashed) == bytes)
    }

    @Test("deleting the Current playset moves CurrentPlayset to the Trash first, so the temporary playset takes over")
    func deletesCurrentPlayset() async throws {
        let copy = try EditingCopy()
        let trash = try FakeTrash()
        try await copy.core().deletePlayset(named: "yo", trash: trash)
        #expect(trash.moved.map(\.lastPathComponent) == ["CurrentPlayset", "Yo.json"])
        let playsets = await copy.playsets()
        #expect(playsets.currentPlaysetName == nil)
        #expect(playsets.current == nil)
        #expect(await copy.playset("Yo") == nil)
    }

    @Test("switching to the temporary playset moves CurrentPlayset to the Trash and leaves the Game-side files")
    func usesTemporaryPlayset() async throws {
        let copy = try EditingCopy()
        let before = try copy.filesBesidePlaysets().filter { $0.key != "Skyve/CurrentPlayset" }
        let trash = try FakeTrash()
        try await copy.core().useTemporaryPlayset(trash: trash)
        #expect(trash.moved.map(\.lastPathComponent) == ["CurrentPlayset"])
        #expect(await copy.playsets().currentPlaysetName == nil)
        #expect(try copy.filesBesidePlaysets() == before)
        try await copy.core().useTemporaryPlayset(trash: trash)
        #expect(trash.moved.count == 1)
    }

    @Test("while a Pending apply waits, the temporary playset isn't switched to")
    func temporaryPlaysetWaitsForPendingApply() async throws {
        let copy = try EditingCopy()
        _ = try await copy.core(FakeProcessProbe(gameRunning: true)).apply(playsetNamed: "Yo-test")
        let trash = try FakeTrash()
        await #expect(throws: PlaysetEditFailure.hasPendingApply("Yo-test")) { try await copy.core().useTemporaryPlayset(trash: trash) }
        #expect(trash.moved.isEmpty)
    }

    @Test("while a Troubleshooting session runs over the Current playset, it isn't deleted, renamed or switched away from")
    func troubleshootingKeepsCurrentPlayset() async throws {
        let copy = try EditingCopy()
        _ = try await copy.core().startTroubleshooting(.mods)
        let trash = try FakeTrash()
        await #expect(throws: PlaysetEditFailure.inTroubleshootingSession("Yo")) { try await copy.core().deletePlayset(named: "Yo", trash: trash) }
        await #expect(throws: PlaysetEditFailure.inTroubleshootingSession("Yo")) { try await copy.core().useTemporaryPlayset(trash: trash) }
        await #expect(throws: PlaysetEditFailure.inTroubleshootingSession("Yo")) { try await copy.core().renamePlayset(named: "Yo", to: "Main") }
        #expect(trash.moved.isEmpty)
        _ = try await copy.core().deletePlayset(named: "Yo-test", trash: trash)
    }

    @Test("when Skyve.exe starts while the Current playset is deleted, the playset is still there", arguments: [1, 2, 3])
    func deleteOfCurrentStoppedBySkyveKeepsPlayset(readsBeforeSkyve: Int) async throws {
        let copy = try EditingCopy()
        let probe = FakeProcessProbe()
        probe.start(skyve: true, afterReads: readsBeforeSkyve)
        let trash = try FakeTrash()
        _ = try? await copy.core(probe).deletePlayset(named: "Yo", trash: trash)
        #expect(!trash.moved.map(\.lastPathComponent).contains("Yo.json"))
        #expect(await copy.playset("Yo") != nil)
    }

    // MARK: Edit

    @Test("saving a playset with no real change rewrites nothing, even one Skyve didn't format", arguments: ["Yo", "Yo-test"])
    func unchangedEditRewritesNothing(name: String) async throws {
        let copy = try EditingCopy()
        let core = copy.core()
        let playset = try #require(await copy.playset(name))
        let enabledMod = try #require(playset.mods.first { $0.isEnabled && $0.package != nil })
        let before = try copy.files()

        for edits: [PlaysetEdit] in [[], [.setModEnabled(try #require(enabledMod.package), true), .setLaunchOptions(playset.launchOptions), .setFavorite(false)]] {
            let saved = try await core.editPlayset(named: name, edits)
            #expect(saved.write == .unchanged)
            #expect(saved.apply == nil)
        }
        #expect(try copy.files() == before)
    }

    @Test("excluding a mod removes its entry, and including one adds it in Skyve's order as Skyve stores a Workshop mod, with the game's Enabled flag")
    func includesAndExcludesMods() async throws {
        let copy = try EditingCopy()
        let core = copy.core()
        let gameFlag = try #require(await core.library().package(Self.errorMod)?.modState?.enabled)
        _ = try await core.editPlayset(named: "Yo-test", [.setModIncluded(Self.transferMod, false), .setModIncluded(Self.errorMod, true)])

        let playset = try #require(await copy.playset("Yo-test"))
        #expect(!playset.mods.contains { $0.package == Self.transferMod })
        let errorMod = try #require(playset.mods.first { $0.package == Self.errorMod })
        #expect(errorMod.relativePath == "%WORKSHOP%/2060000000")
        #expect(errorMod.workshopID == 2060000000)
        #expect(errorMod.isEnabled == (gameFlag == .enabled))
        let index = try #require(playset.mods.firstIndex(of: errorMod))
        #expect(playset.mods[..<index].allSatisfy { $0.relativePath < errorMod.relativePath })
        #expect(playset.mods[(index + 1)...].allSatisfy { $0.relativePath > errorMod.relativePath })
        #expect(playset.roundTrip == .identical)
    }

    @Test("including and excluding an asset adds or removes its entry")
    func includesAndExcludesAssets() async throws {
        let copy = try EditingCopy()
        let core = copy.core()
        let library = await core.library()
        let house = try #require(library.package(Self.sampleHouses)?.assets.first)
        let bin = try #require(library.package(.workshop(1330000000))?.assets.first)
        _ = try await core.editPlayset(named: "Yo-test", [.setAssetIncluded(gamePath: house.gamePath, true), .setAssetIncluded(gamePath: bin.gamePath, false)])

        let playset = try #require(await copy.playset("Yo-test"))
        let added = try #require(playset.assets.last)
        #expect(added.package == Self.sampleHouses)
        #expect(added.relativePath == "%WORKSHOP%/3520000000/\(house.relativePath)")
        #expect(added.workshopID == 3520000000)
        #expect(!playset.assets.contains { $0.localPath.hasSuffix(bin.relativePath) && $0.package == .workshop(1330000000) })
    }

    @Test("an edit keeps unknown fields where they are and every entry's path token")
    func editKeepsUnknownFieldsAndTokens() async throws {
        let copy = try EditingCopy()
        try copy.addUnknownField(to: "Yo")
        try copy.fixtures.write(
            try copy.text(of: "Yo").replacing("\"SteamId\": 2040656402\r\n", with: "\"SteamId\": 2040656402,\r\n      \"Extra\": \"kept\"\r\n"),
            to: "GameData/\(Self.profiles)/Yo.json"
        )
        let before = try #require(await copy.playset("Yo"))
        _ = try await copy.core().editPlayset(named: "Yo", [.setModEnabled(Self.transferMod, false)])

        let text = try copy.text(of: "Yo")
        #expect(text.contains("\"Public\": false,\r\n  \"FutureField\": {\r\n    \"Nested\": [\r\n      1.50,"))
        #expect(text.contains("\"SteamId\": 2040656402,\r\n      \"Extra\": \"kept\"\r\n"))
        let after = try #require(await copy.playset("Yo"))
        #expect(after.mods.map(\.relativePath) == before.mods.map(\.relativePath))
        #expect(after.assets.map(\.relativePath) == before.assets.map(\.relativePath))
        #expect(after.roundTrip == .identical)
    }

    @Test("an edit to the Current playset is applied to the Game-side files")
    func editToCurrentApplies() async throws {
        let copy = try EditingCopy()
        let saved = try await copy.core().editPlayset(named: "Yo", [.setModIncluded(Self.errorMod, true)])

        guard case .rewritten = saved.write else { Issue.record("not saved: \(saved.write)"); return }
        guard case .success(.applied(let preview)) = saved.apply else { Issue.record("not applied: \(String(describing: saved.apply))"); return }
        #expect(preview.playsetName == "Yo")
        let library = await copy.core().library()
        #expect(library.package(Self.errorMod)?.modState?.isIncluded == true)
    }

    @Test("while the game runs, an edit to the Current playset is saved and its apply waits")
    func editToCurrentWhileGameRunsIsPending() async throws {
        let copy = try EditingCopy()
        let core = copy.core(FakeProcessProbe(gameRunning: true))
        let gameSide = try copy.filesBesidePlaysets()
        let saved = try await core.editPlayset(named: "Yo", [.setModIncluded(Self.errorMod, true)])

        guard case .success(.pending(let pending)) = saved.apply else { Issue.record("not pending: \(String(describing: saved.apply))"); return }
        #expect(pending.playsetName == "Yo")
        #expect(try #require(await copy.playset("Yo")).mods.contains { $0.package == Self.errorMod })
        #expect(try copy.filesBesidePlaysets() == gameSide)
    }

    @Test("an edit to another playset is saved without applying it")
    func editToOtherPlaysetDoesntApply() async throws {
        let copy = try EditingCopy()
        let gameSide = try copy.filesBesidePlaysets()
        let saved = try await copy.core().editPlayset(named: "Yo-test", [.setModIncluded(Self.errorMod, true)])
        #expect(saved.apply == nil)
        #expect(try copy.filesBesidePlaysets() == gameSide)
    }

    /// The goldens: Wine Skyve's own playset operations, from the snapshot before to the
    /// snapshot after. A new empty playset is in the Apply goldens, since Skyve applied it.
    @Test("each playset operation writes the same bytes as Wine Skyve", arguments: GoldenPlaysetOperation.allCases)
    func editedPlaysetBytesMatchSkyve(operation: GoldenPlaysetOperation) async throws {
        let run = try GoldenRun(before: operation.before)
        try await operation.run(on: run.core())

        let before = GoldenRun.files(of: operation.before)
        var skyve = GoldenRun.files(of: operation.after)
        #expect(skyve != before)
        if operation == .rename {
            // Skyve left CurrentPlayset naming a playset that no longer exists; the app keeps
            // the renamed playset current.
            skyve["Skyve/CurrentPlayset"] = Data("New Playsetaaaaaaaaaaa".utf8)
        }
        let ours = run.files()
        for file in Set(ours.keys).union(skyve.keys).sorted() {
            #expect(ours[file] == skyve[file], "\(file)")
        }
    }

    // MARK: Merge and exclude

    @Test("merging a playset into the Current playset includes its mods with their Enabled flags and its assets, keeps its missing entries, and applies")
    func mergesPlayset() async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write("Yo-test", to: "GameData/Skyve/CurrentPlayset")
        // Yo-test has HardMode on where Yo has it off, and Yo stores a Required mod as off.
        let hardMode = "%CITIES%/Cities.app/Contents/Resources/Files/Mods/HardMode"
        try copy.setEnabled(true, of: hardMode, in: "Yo-test")
        let library = await copy.core().library()
        let required = try #require(await copy.playset("Yo")?.mods.first { $0.package.flatMap(library.package)?.isRequired == true })
        try copy.setEnabled(false, of: required.relativePath, in: "Yo")

        let outcome = try await copy.core().editPlayset(named: "Yo-test", [.mergeEntries(fromPlaysetNamed: "Yo")])

        let merged = try #require(await copy.playset("Yo-test"))
        let other = try #require(await copy.playset("Yo"))
        #expect(merged.mods.first { $0.relativePath == hardMode }?.isEnabled == false)
        #expect(merged.mods.first { $0.relativePath == required.relativePath }?.isEnabled == true)
        func mods(_ playset: Playset) -> Set<String> {
            Set(playset.mods.filter { $0.relativePath != required.relativePath }.map { "\($0.relativePath.lowercased()) \($0.isEnabled)" })
        }
        #expect(mods(merged) == mods(other))
        #expect(Set(merged.assets.map { $0.relativePath.lowercased() }) == Set(other.assets.map { $0.relativePath.lowercased() }))
        #expect(merged.mods.contains(where: \.isMissing) == other.mods.contains(where: \.isMissing))
        guard case .success(.applied) = outcome.apply else { Issue.record("not applied: \(String(describing: outcome.apply))"); return }
        let preview = try #require(await copy.core().applyPreview(ofPlaysetNamed: "Yo-test"))
        #expect(preview.files.allSatisfy { $0.write == .unchanged })
    }

    @Test("merging a playset the target already holds, or combining a playset with itself, rewrites nothing")
    func mergeOfContainedPlaysetChangesNothing() async throws {
        let copy = try EditingCopy()
        let before = try copy.files()
        let outcome = try await copy.core().editPlayset(named: "Yo", [.mergeEntries(fromPlaysetNamed: "Yo-test"), .mergeEntries(fromPlaysetNamed: "yo"), .removeEntries(ofPlaysetNamed: "Yo")])
        #expect(outcome.write == .unchanged)
        #expect(try copy.files() == before)
    }

    @Test("excluding another playset's items removes its mods and assets from the Current playset, except the Required mods")
    func excludesPlaysetItems() async throws {
        let copy = try EditingCopy()
        let library = await copy.core().library()
        let other = try #require(await copy.playset("Yo-test"))
        let required = Set(other.mods.compactMap(\.package).filter { library.package($0)?.isRequired == true })
        try #require(!required.isEmpty)

        _ = try await copy.core().editPlayset(named: "Yo", [.removeEntries(ofPlaysetNamed: "Yo-test")])

        let excluded = try #require(await copy.playset("Yo"))
        #expect(Set(excluded.mods.compactMap(\.package)).intersection(other.mods.compactMap(\.package)) == required)
        #expect(Set(excluded.assets.map { $0.relativePath.lowercased() }).isDisjoint(with: other.assets.map { $0.relativePath.lowercased() }))
        #expect(!excluded.assets.isEmpty)
        let applied = await copy.core().library()
        #expect(other.mods.compactMap(\.package).filter { !required.contains($0) }.allSatisfy { applied.package($0)?.modState?.isIncluded == false })
    }

    // MARK: A package in other playsets

    @Test("including a package in another playset adds its mod and every asset, and excluding it removes them", arguments: [errorMod, Package.ID.workshop(2102000000)])
    func includesPackageInPlayset(id: Package.ID) async throws {
        let copy = try EditingCopy()
        let package = try #require(await copy.core().library().package(id))
        try #require(try #require(await copy.playset("Yo-test")).inclusion(of: package) == .absent)

        if let asset = package.assets.first {
            _ = try await copy.core().editPlayset(named: "Yo-test", [.setAssetIncluded(gamePath: asset.gamePath, true)])
            let partly: PackageInclusion = package.assets.count > 1 || package.mod != nil ? .partly : .whole
            #expect(try #require(await copy.playset("Yo-test")).inclusion(of: package) == partly)
        }
        _ = try await copy.core().editPlayset(named: "Yo-test", [.setPackageIncluded(id, true)])
        #expect(try #require(await copy.playset("Yo-test")).inclusion(of: package) == .whole)
        // The library's Included column agrees with the playset's own matching.
        let included = PlaysetMembership(await copy.playset("Yo-test"))
        #expect(package.mod == nil || included.includesMod(of: package))
        #expect(package.assets.allSatisfy { included.includes($0) && included.hasAssetEntry(atGamePath: $0.gamePath) })

        _ = try await copy.core().editPlayset(named: "Yo-test", [.setPackageIncluded(id, false)])
        #expect(try #require(await copy.playset("Yo-test")).inclusion(of: package) == .absent)
        let excluded = PlaysetMembership(await copy.playset("Yo-test"))
        #expect(!excluded.includesMod(of: package) && !excluded.hasModEntry(for: id))
        #expect(!package.assets.contains { excluded.includes($0) })
    }

    @Test("including a package in every playset saves each changed playset in one write and applies the Current playset")
    func includesPackageInEveryPlayset() async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write("{ not json", to: "GameData/\(Self.profiles)/Broken.json")
        let outcome = try await copy.core().editEveryPlayset([.setPackageIncluded(Self.errorMod, true)])

        #expect(Set(outcome.changed) == ["Yo", "Yo-test"])
        #expect(outcome.unreadable == ["Broken"])
        guard case .success(.applied) = outcome.apply else { Issue.record("not applied: \(String(describing: outcome.apply))"); return }
        let package = try #require(await copy.core().library().package(Self.errorMod))
        #expect(package.modState?.isIncluded == true)
        for playset in await copy.playsets().playsets { #expect(playset.inclusion(of: package) == .whole) }

        // Excluding a Required mod's package everywhere leaves its mod in every playset.
        let library = await copy.core().library()
        let required = try #require(library.packages.first { $0.isRequired && $0.mod != nil })
        _ = try await copy.core().editEveryPlayset([.setPackageIncluded(required.id, false)])
        for playset in await copy.playsets().playsets { #expect(playset.mods.contains { $0.package == required.id }) }
    }

    @Test("when Skyve.exe starts while every playset is being changed, none is", arguments: [1, 2])
    func everyPlaysetStoppedBySkyveChangesNothing(readsBeforeSkyve: Int) async throws {
        let copy = try EditingCopy()
        let probe = FakeProcessProbe()
        let before = try copy.files()
        probe.start(skyve: true, afterReads: readsBeforeSkyve)
        await #expect(throws: PlaysetEditFailure.write(.refused(.skyveRunning))) {
            try await copy.core(probe).editEveryPlayset([.setPackageIncluded(Self.errorMod, true)])
        }
        #expect(try copy.files() == before)
    }

    // MARK: Load Order Mod playsets

    /// A Load Order Mod playset as its `XmlSerializer` writes one, with Windows separators.
    static let loadOrderModPlayset = """
        <?xml version="1.0" encoding="utf-8"?>\r
        <LoadOrderProfile xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">\r
          <Mods>\r
            <Mod>\r
              <IsEnabled>true</IsEnabled>\r
              <IsIncluded>true</IsIncluded>\r
              <LoadOrder>0</LoadOrder>\r
              <DisplayText>SampleError</DisplayText>\r
              <IncludedPath>%WORKSHOP%\\2060000000</IncludedPath>\r
            </Mod>\r
            <Mod>\r
              <IsEnabled>false</IsEnabled>\r
              <IsIncluded>true</IsIncluded>\r
              <IncludedPath>%CITIES%/Cities.app/Contents/Resources/Files/Mods/HardMode</IncludedPath>\r
            </Mod>\r
            <Mod>\r
              <IsEnabled>true</IsEnabled>\r
              <IsIncluded>false</IsIncluded>\r
              <IncludedPath>%WORKSHOP%\\2810000000</IncludedPath>\r
            </Mod>\r
          </Mods>\r
          <Assets>\r
            <Asset>\r
              <IncludedPath>%WORKSHOP%\\2102000000\\Sample Asset 001.crp</IncludedPath>\r
              <IsIncluded>true</IsIncluded>\r
            </Asset>\r
            <Asset>\r
              <IncludedPath>%WORKSHOP%\\2102000000\\Sample Asset 002.crp</IncludedPath>\r
              <IsIncluded>false</IsIncluded>\r
            </Asset>\r
          </Assets>\r
          <ExcludedDLCs>\r
            <DLC>AfterDarkDLC</DLC>\r
            <DLC>ModderPack15</DLC>\r
          </ExcludedDLCs>\r
          <SkipFilePath>%LOCALAPPDATA%/LoadingScreenMod/SkipPrefabs.txt</SkipFilePath>\r
          <LoadEnabled>false</LoadEnabled>\r
        </LoadOrderProfile>
        """

    @Test("converts Load Order Mod playsets as Skyve does, moving each file into Legacy, and leaves a taken name or an unreadable file in place")
    func convertsLoadOrderModPlaysets() async throws {
        let copy = try EditingCopy()
        let folder = "GameData/LoadOrder/LOMPlaysets"
        try copy.fixtures.write(Self.loadOrderModPlayset, to: "\(folder)/Old.xml")
        try copy.fixtures.write(Self.loadOrderModPlayset, to: "\(folder)/yo.xml")
        try copy.fixtures.write("<LoadOrderProfile><ExcludedDLCs><DLC>NoSuchDLC</DLC></ExcludedDLCs></LoadOrderProfile>", to: "\(folder)/Broken.xml")
        try copy.fixtures.write("", to: "GameData/LoadingScreenMod/SkipPrefabs.txt")
        let original = try copy.fixtures.read("\(folder)/Old.xml")
        #expect(await copy.core().loadOrderModPlaysetsToConvert() == ["Broken", "Old"])

        let conversion = try await copy.core().convertLoadOrderModPlaysets()

        #expect(conversion.converted == ["Old"])
        #expect(Set(conversion.skipped.keys) == ["Broken", "yo"])
        #expect(try copy.fixtures.read("\(folder)/Legacy/Old.xml") == original)
        #expect(!FileManager.default.fileExists(atPath: copy.fixtures.folder.appending(path: "\(folder)/Old.xml").path(percentEncoded: false)))
        #expect(try copy.fixtures.read("\(folder)/yo.xml") == original)
        #expect(await copy.playset("Broken") == nil)
        try Self.expectConverted(try #require(await copy.playset("Old")), roots: copy.roots)
        #expect(try copy.text(of: "Old").contains(#""AutoSave": false"#))
    }

    @Test("when Skyve.exe starts during a conversion, the file stays where it was and no playset is written", arguments: [1, 2, 3])
    func conversionStoppedBySkyveChangesNothing(readsBeforeSkyve: Int) async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write(Self.loadOrderModPlayset, to: "GameData/LoadOrder/LOMPlaysets/Old.xml")
        let before = try copy.files()
        let probe = FakeProcessProbe()
        probe.start(skyve: true, afterReads: readsBeforeSkyve)
        do {
            let conversion = try await copy.core(probe).convertLoadOrderModPlaysets()
            #expect(conversion.converted.isEmpty)
            #expect(conversion.stopped != nil)
        } catch {
            #expect(error == .write(.refused(.skyveRunning)))
        }
        #expect(try copy.files().filter { !$0.key.hasPrefix("GameData/LoadOrder/LOMPlaysets/Legacy") } == before)
    }

    @Test("importing a Load Order Mod playset converts it and leaves the file where it is")
    func importsLoadOrderModPlayset() async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write(Self.loadOrderModPlayset, to: "Downloads/Old.xml")
        try copy.fixtures.write("", to: "GameData/LoadingScreenMod/SkipPrefabs.txt")
        let file = copy.fixtures.folder.appending(path: "Downloads/Old.xml")
        try await copy.core().importPlayset(from: file)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        try Self.expectConverted(try #require(await copy.playset("Old")), roots: copy.roots)
    }

    /// The golden: one Load Order Mod playset in `LoadOrder/LOMPlaysets/`, and what Wine Skyve
    /// made of it when it started: the new playset, last used when the file was last written,
    /// and the file moved into `Legacy/`. Git keeps no modification dates, so the copy's file
    /// gets back the one Skyve stamped. Skyve's start writes other files too; only the
    /// conversion is compared.
    @Test(
        "converting a Load Order Mod playset writes the same playset as Wine Skyve",
        .disabled("Pending: Goldens/2026-11-29/lom-convert/{before,after}, a Load Order Mod playset in LOMPlaysets and Wine Skyve's conversion of it")
    )
    func convertsLoadOrderModPlaysetToSkyveBytes() async throws {
        let folder = "LoadOrder/LOMPlaysets"
        let beforeData = GoldenRun.gameData(of: "lom-convert/before", run: GoldenRun.operationsRun)
        let afterData = GoldenRun.gameData(of: "lom-convert/after", run: GoldenRun.operationsRun)
        let names = try FileManager.default.contentsOfDirectory(atPath: beforeData.appending(path: folder).path(percentEncoded: false))
            .filter { $0.lowercased().hasSuffix(".xml") }
        let file = try #require(names.count == 1 ? names.first : nil, "\(names)")
        let name = String(file.dropLast(".xml".count))
        let playset = "Skyve/Profiles/\(name).json"
        let skyve = try #require(GoldenRun.files(of: "lom-convert/after", run: GoldenRun.operationsRun)[playset])
        #expect(GoldenRun.files(of: "lom-convert/before", run: GoldenRun.operationsRun)[playset] == nil)

        let run = try GoldenRun(before: "lom-convert/before", run: GoldenRun.operationsRun)
        let (lastUsed, timeZone) = try GoldenRun.lastUsed(of: name, in: "lom-convert/after", run: GoldenRun.operationsRun)
        let input = run.roots.gameData.appending(path: "\(folder)/\(file)")
        try FileManager.default.setAttributes([.modificationDate: lastUsed], ofItemAtPath: input.path(percentEncoded: false))

        let conversion = try await run.core().convertLoadOrderModPlaysets(timeZone: timeZone)

        #expect(conversion.converted == [name])
        #expect(run.files()[playset] == skyve)
        let moved = "\(folder)/Legacy/\(file)"
        let skyveMoved = try #require(FileManager.default.contents(atPath: afterData.appending(path: moved).path(percentEncoded: false)))
        #expect(FileManager.default.contents(atPath: run.roots.gameData.appending(path: moved).path(percentEncoded: false)) == skyveMoved)
        #expect(!FileManager.default.fileExists(atPath: input.path(percentEncoded: false)))
    }

    /// What Skyve makes of ``loadOrderModPlayset``: the included entries only, with `/`
    /// separators, Workshop ids from the paths, the DLCs and the Loading Screen Mod settings.
    static func expectConverted(_ playset: Playset, roots: Roots) throws {
        #expect(playset.mods.map(\.relativePath) == ["%WORKSHOP%/2060000000", "%CITIES%/Cities.app/Contents/Resources/Files/Mods/HardMode"])
        #expect(playset.mods.map(\.isEnabled) == [true, false])
        #expect(playset.mods.map(\.workshopID) == [2060000000, nil])
        #expect(playset.mods.first?.package == errorMod)
        #expect(playset.assets.map(\.relativePath) == ["%WORKSHOP%/2102000000/Sample Asset 001.crp"])
        #expect(playset.assets.allSatisfy { !$0.isMissing })
        #expect(playset.excludedDLCs == [369150, 2148903])
        let skipFile = roots.seenByGame.gameData + "/LoadingScreenMod/SkipPrefabs.txt"
        #expect(playset.loadingScreenModSettings == LoadingScreenModSettings(loadEnabled: false, loadUsed: true, skipFile: skipFile, useSkipFile: true))
    }

    // MARK: Usage

    @Test("picking a usage finds the included packages the Compatibility snapshot says don't suit it, and none for any usage or with no snapshot")
    func findsPackagesUnsuitedToUsage() async throws {
        let copy = try EditingCopy()
        let core = copy.core()
        #expect(await core.packagesUnsuited(for: .assetCreation, inPlaysetNamed: "Yo").isEmpty)
        try core.importCompatibilitySnapshot(now: CompatibilityTests.importDate)
        #expect(await core.packagesUnsuited(for: .any, inPlaysetNamed: "Yo").isEmpty)
        #expect(await core.packagesUnsuited(for: .cityBuilding, inPlaysetNamed: "Yo").isEmpty)

        let unsuited = await core.packagesUnsuited(for: .assetCreation, inPlaysetNamed: "Yo")
        // The snapshot marks CS Sample Map and Trade Sample Manager for city building only; Harmony,
        // Patch Loader and the Companion mod suit every usage.
        #expect(unsuited.map(\.id) == [.workshop(841000000), Self.transferMod])

        _ = try await core.editPlayset(named: "Yo", unsuited.map { .setPackageIncluded($0.id, false) } + [.setUsage(.assetCreation)])
        let playset = try #require(await copy.playset("Yo"))
        #expect(playset.usage == .assetCreation)
        #expect(await core.packagesUnsuited(for: .assetCreation, inPlaysetNamed: "Yo").isEmpty)
    }

    // MARK: Loading Screen Mod

    @Test("editing the Loading Screen Mod settings changes only those members, and an Apply of the Current playset copies them")
    func editsLoadingScreenModSettings() async throws {
        let copy = try EditingCopy()
        try copy.fixtures.write(ApplyPreviewTests.lsmFile(loadUsed: true, skipFile: nil), to: "GameData/LoadingScreenModRevisited.xml")
        let original = try copy.text(of: "Yo")
        let skipFile = copy.roots.seenByGame.gameData + "/skip.txt"
        let settings = LoadingScreenModSettings(loadEnabled: true, loadUsed: false, skipFile: skipFile, useSkipFile: true)

        let outcome = try await copy.core().editPlayset(named: "Yo", [.setLoadingScreenModSettings(settings)])

        #expect(try #require(await copy.playset("Yo")).loadingScreenModSettings == settings)
        let edited = try copy.text(of: "Yo")
        #expect(edited.replacing(#""LoadUsed": false"#, with: #""LoadUsed": true"#).replacing(#""SkipFile": "\#(skipFile)""#, with: #""SkipFile": null"#).replacing(#""UseSkipFile": true"#, with: #""UseSkipFile": false"#) == original)
        guard case .success(.applied) = outcome.apply else { Issue.record("not applied: \(String(describing: outcome.apply))"); return }
        let lsm = try copy.fixtures.read("GameData/LoadingScreenModRevisited.xml")
        #expect(lsm.contains("<loadUsed>false</loadUsed>"))
        #expect(lsm.contains("<skipFile>\(skipFile)</skipFile>"))

        let before = try copy.files()
        let again = try await copy.core().editPlayset(named: "Yo", [.setLoadingScreenModSettings(settings)])
        #expect(again.write == .unchanged)
        #expect(try copy.files() == before)
    }

    // MARK: Import

    @Test("imports a playset file, or the playset in Skyve's log zip, with its bytes, leaving the player's file in place", arguments: PlaysetImportSource.allCases)
    func importsPlayset(source: PlaysetImportSource) async throws {
        let copy = try EditingCopy()
        // Skyve writes the log zip's playset, so a Skyve-written one stands in for it.
        let original = try copy.bytes(of: "Yo")
        let file = copy.fixtures.folder.appending(path: "Downloads/\(source.fileName)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let contents = try source.contents(from: original)
        try contents.write(to: file)

        let name = try await copy.core().importPlayset(from: file)

        #expect(name == "Shared")
        // A log zip's playset is temporary, which Skyve's next start deletes; the import keeps it.
        #expect(try copy.bytes(of: "Shared") == original)
        #expect(try Data(contentsOf: file) == contents)
        #expect(try #require(await copy.playset("Shared")).mods.count == #require(await copy.playset("Yo")).mods.count)
    }

    @Test("exports a playset's file with its bytes, even in Read-only mode, and imports it back the same")
    func exportsPlayset() async throws {
        let copy = try EditingCopy()
        let file = copy.fixtures.folder.appending(path: "Desktop/Yo-test.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Yo-test isn't formatted as Skyve writes, so a re-serialised copy would differ.
        let original = try copy.bytes(of: "Yo-test")

        try Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).exportPlayset(named: "Yo-test", to: file)
        #expect(try Data(contentsOf: file) == original)

        try await copy.core().importPlayset(from: file, as: "Back")
        #expect(try copy.bytes(of: "Back") == original)
    }

    @Test("refuses a file that holds no readable playset, or a taken name, and writes nothing", arguments: PlaysetImportDamage.allCases)
    func importRefusesDamage(damage: PlaysetImportDamage) async throws {
        let copy = try EditingCopy()
        let file = copy.fixtures.folder.appending(path: "Downloads/\(damage.fileName)")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try damage.contents(from: try copy.bytes(of: "Yo-test")).write(to: file)
        let before = try copy.files()

        await #expect(throws: PlaysetEditFailure.self) { try await copy.core().importPlayset(from: file) }
        #expect(try copy.files() == before)
    }

    // MARK: Write gate

    @Test("in Read-only mode every playset operation is refused and nothing is written", arguments: PlaysetOperation.allCases)
    func readOnlyModeRefuses(operation: PlaysetOperation) async throws {
        let copy = try EditingCopy()
        let before = try copy.files()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe())
        await #expect(throws: PlaysetEditFailure.write(.refused(.readOnlyModeOn))) { try await operation.run(on: core) }
        #expect(try copy.files() == before)
    }

    @Test("while Skyve.exe runs every playset operation is refused and nothing is written", arguments: PlaysetOperation.allCases)
    func skyveRunningRefuses(operation: PlaysetOperation) async throws {
        let copy = try EditingCopy()
        let before = try copy.files()
        let core = copy.core(FakeProcessProbe(skyveRunning: true))
        await #expect(throws: PlaysetEditFailure.write(.refused(.skyveRunning))) { try await operation.run(on: core) }
        #expect(try copy.files() == before)
    }

    @Test("while the game runs, playsets can still be created, renamed, deleted and edited")
    func gameRunningAllowsPlaysetFiles() async throws {
        let copy = try EditingCopy()
        let core = copy.core(FakeProcessProbe(gameRunning: true))
        try await core.createPlayset(named: "New", from: .empty)
        try await core.duplicatePlayset(named: "New", as: "Other")
        try await core.renamePlayset(named: "Other", to: "Renamed")
        _ = try await core.editPlayset(named: "Renamed", [.setFavorite(true)])
        let trash = try FakeTrash()
        _ = try await core.deletePlayset(named: "New", trash: trash)
        #expect(trash.moved.map(\.lastPathComponent) == ["New.json"])
        #expect(try #require(await copy.playset("Renamed")).isFavorite)
        #expect(await copy.playset("New") == nil)
    }
}

/// One of the playset operations, for the tests that every one of them is refused.
enum PlaysetOperation: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case create, createFromGame, duplicate, rename, delete, edit, editCurrent, importFile, merge, exclude, everyPlayset, convertLoadOrderMod, useTemporary, editLoadingScreenMod

    var testDescription: String { rawValue }

    func run(on core: Core) async throws {
        switch self {
        case .create: try await core.createPlayset(named: "New", from: .empty)
        case .createFromGame: try await core.createPlayset(named: "New", from: .gameSideFiles)
        case .duplicate: try await core.duplicatePlayset(named: "Yo", as: "New")
        case .rename: try await core.renamePlayset(named: "Yo-test", to: "New")
        case .delete: _ = try await core.deletePlayset(named: "Yo-test", trash: FakeTrash())
        case .edit: _ = try await core.editPlayset(named: "Yo-test", [.setFavorite(true)])
        case .editCurrent: _ = try await core.editPlayset(named: "Yo", [.setFavorite(true)])
        case .merge: _ = try await core.editPlayset(named: "Yo-test", [.mergeEntries(fromPlaysetNamed: "Yo")])
        case .exclude: _ = try await core.editPlayset(named: "Yo", [.removeEntries(ofPlaysetNamed: "Yo-test")])
        case .everyPlayset: _ = try await core.editEveryPlayset([.setPackageIncluded(PlaysetEditingTests.errorMod, true)])
        case .convertLoadOrderMod: _ = try await core.convertLoadOrderModPlaysets()
        case .useTemporary: try await core.useTemporaryPlayset(trash: FakeTrash())
        case .editLoadingScreenMod: _ = try await core.editPlayset(named: "Yo", [.setLoadingScreenModSettings(LoadingScreenModSettings(loadEnabled: false, loadUsed: false, skipFile: nil, useSkipFile: false))])
        case .importFile:
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/New.json")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{ "Mods": [] }"#.utf8).write(to: file)
            try await core.importPlayset(from: file)
        }
    }
}

/// Where an imported playset comes from: its own file, or Skyve's log zip, where it is marked
/// temporary.
enum PlaysetImportSource: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case json, logZip, storedLogZip, forwardSlashLogZip

    var testDescription: String { rawValue }
    var fileName: String { self == .json ? "Shared.json" : "Shared.zip" }

    func contents(from playset: Data) throws -> Data {
        let temporary = Data(String(decoding: playset, as: UTF8.self).replacing(#""Temporary": false"#, with: #""Temporary": true"#).utf8)
        let other = (name: "log_simple.txt", contents: Data("A log line\r\n".utf8))
        switch self {
        case .json: return playset
        case .logZip: return TestZip.make([other, (name: #"Skyve\LogProfile.json"#, contents: temporary)])
        case .storedLogZip: return TestZip.make([(name: #"Skyve\LogProfile.json"#, contents: temporary)], method: .stored)
        case .forwardSlashLogZip: return TestZip.make([(name: "Skyve/LogProfile.json", contents: temporary)])
        }
    }
}

/// An import that must be refused.
enum PlaysetImportDamage: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case notJSON, notAPlayset, zipWithoutPlayset, truncatedZip, damagedEntry, nameTaken

    var testDescription: String { rawValue }
    var fileName: String {
        switch self {
        case .notJSON, .notAPlayset: "Shared.json"
        case .zipWithoutPlayset, .truncatedZip, .damagedEntry: "Shared.zip"
        case .nameTaken: "yo.json"
        }
    }

    func contents(from playset: Data) -> Data {
        switch self {
        case .notJSON: return Data("{ not json".utf8)
        case .notAPlayset: return Data(#"{ "Mods": 3 }"#.utf8)
        case .zipWithoutPlayset: return TestZip.make([(name: "log_simple.txt", contents: Data("A log line".utf8))])
        case .truncatedZip: return TestZip.make([(name: #"Skyve\LogProfile.json"#, contents: playset)]).dropLast(30)
        case .damagedEntry:
            // The directory still points at the entry, but its compressed stream is spoilt.
            var zip = TestZip.make([(name: #"Skyve\LogProfile.json"#, contents: playset)])
            zip.replaceSubrange(60..<80, with: Data(repeating: 0xFF, count: 20))
            return zip
        case .nameTaken: return playset
        }
    }
}

/// A temporary copy of the fixtures with its own app storage, opened with writes allowed.
private struct EditingCopy {
    let fixtures: TemporaryFixtures
    let roots: Roots

    init() throws {
        fixtures = try TemporaryFixtures()
        var roots = fixtures.roots
        roots.appStorage = fixtures.folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        self.roots = roots
    }

    func core(_ probe: FakeProcessProbe = FakeProcessProbe()) -> Core {
        Core.open(roots: roots, processProbe: probe, writePolicy: .allowing)
    }

    func playsets() async -> Playsets {
        await core().playsets()
    }

    func playset(_ name: String) async -> Playset? {
        await playsets().playsets.first { $0.name == name }
    }

    func url(of name: String) -> URL {
        roots.gameData.appending(path: "\(PlaysetEditingTests.profiles)/\(name).json")
    }

    func bytes(of name: String) throws -> Data {
        try Data(contentsOf: url(of: name))
    }

    func text(of name: String) throws -> String {
        String(decoding: try bytes(of: name), as: UTF8.self)
    }

    /// Sets the stored Enabled flag of the mod entry with this path, by hand.
    func setEnabled(_ enabled: Bool, of relativePath: String, in name: String) throws {
        let entry = "\"RelativePath\": \"\(relativePath)\""
        let text = try text(of: name)
        let edited = text.replacing("\"Enabled\": \(!enabled),\r\n      \(entry)", with: "\"Enabled\": \(enabled),\r\n      \(entry)")
        try #require(edited != text)
        try fixtures.write(edited, to: "GameData/\(PlaysetEditingTests.profiles)/\(name).json")
    }

    /// Adds a field Skyve doesn't write after the playset's last one.
    func addUnknownField(to name: String) throws {
        let text = try text(of: name)
        try #require(text.hasSuffix("\"Public\": false\r\n}"))
        try fixtures.write(
            text.replacing("\"Public\": false\r\n}", with: "\"Public\": false,\r\n  \"FutureField\": {\r\n    \"Nested\": [\r\n      1.50,\r\n      \"a \\\"quoted\\\" \\u00e9\"\r\n    ]\r\n  }\r\n}"),
            to: "GameData/\(PlaysetEditingTests.profiles)/\(name).json"
        )
    }

    /// Every file in the Game data folder and, under `AppStorage/`, app storage, with its bytes and modification date.
    /// The files outside the playsets: the Game-side files and app storage.
    func filesBesidePlaysets() throws -> [String: EditedFileState] {
        try files().filter { !$0.key.hasPrefix(PlaysetEditingTests.profiles) && !$0.key.hasPrefix("AppStorage/") }
    }

    func files() throws -> [String: EditedFileState] {
        var files: [String: EditedFileState] = [:]
        for (label, base) in [("", roots.gameData), ("AppStorage/", roots.appStorage)] {
            guard let base else { continue }
            let enumerator = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey])
            let prefix = base.resolvingSymlinksInPath().path(percentEncoded: false)
            while let url = enumerator?.nextObject() as? URL {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
                guard values.isRegularFile == true else { continue }
                let path = url.resolvingSymlinksInPath().path(percentEncoded: false)
                let key = label + String(path.dropFirst(prefix.hasSuffix("/") ? prefix.count : prefix.count + 1))
                files[key] = EditedFileState(bytes: try Data(contentsOf: url), modified: values.contentModificationDate)
            }
        }
        return files
    }
}

private struct EditedFileState: Equatable {
    var bytes: Data
    var modified: Date?
}

/// One of Wine Skyve's playset operations in the goldens.
enum GoldenPlaysetOperation: String, CaseIterable, CustomTestStringConvertible, Sendable {
    case rename, createFromGame, include, enable

    var testDescription: String { rawValue }

    var before: String {
        switch self {
        case .rename: "16-093926"
        case .createFromGame: "17-093936"
        case .include: "18-094000"
        case .enable: "19-094033"
        }
    }

    var after: String {
        switch self {
        case .rename: "17-093936"
        case .createFromGame: "18-094000"
        case .include: "19-094033"
        case .enable: "20-094041"
        }
    }

    /// Sample Tiles 2, which Skyve included in the Current playset, then enabled.
    static let tiles = Package.ID.workshop(WorkshopID(2860000000))

    func run(on core: Core) async throws {
        switch self {
        case .rename:
            try await core.renamePlayset(named: "New Playset", to: "New Playsetaaaaaaaaaaa")
        case .createFromGame:
            let (now, timeZone) = try GoldenRun.lastUsed(of: "New Playset", in: after)
            try await core.createPlayset(named: "New Playset", from: .gameSideFiles, now: now, timeZone: timeZone)
        case .include:
            _ = try await core.editPlayset(named: "New Playset", [.setModIncluded(Self.tiles, true)])
        case .enable:
            _ = try await core.editPlayset(named: "New Playset", [.setModEnabled(Self.tiles, true)])
        }
    }
}
