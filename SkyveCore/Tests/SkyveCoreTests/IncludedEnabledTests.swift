import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// Skyve's simple mode, **Enabled** exactly when **Included**, on private copies of the
/// fixtures opened with writes allowed.
@Suite("Included and Enabled")
struct IncludedEnabledTests {
    @Test("before a launch, every installed Mod gets a flag matching whether it is Included, and a second match rewrites nothing")
    func matchesEnabledToIncluded() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)

        let changed = try await core.matchEnabledToIncluded()

        #expect(!changed.isEmpty)
        let files = await core.gameSideFiles()
        for package in await core.library().packages where package.mod != nil {
            let state = files.modState(at: package.gamePath)
            #expect(state.enabled == (state.isIncluded ? .enabled : .disabled), "\(package.gamePath)")
        }
        let settings = copy.url("GameData/userGameState.cgs")
        let modified = try settings.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(try await core.matchEnabledToIncluded() == [])
        #expect(try settings.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified)
    }

    @Test("excludes every Included Mod that isn't Enabled, never a Required mod, and a second pass excludes nothing")
    func excludesDisabledMods() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let before = await core.library().packages.filter { $0.mod != nil }

        let excluded = try await core.excludeDisabledMods()

        #expect(!excluded.isEmpty)
        let files = await core.gameSideFiles()
        for package in before {
            let was = try #require(package.modState)
            let now = files.modState(at: package.gamePath)
            if package.isRequired {
                #expect(now.isIncluded == was.isIncluded, "\(package.gamePath)")
            } else {
                #expect(now.isIncluded == (was.isIncluded && was.enabled.isEnabled), "\(package.gamePath)")
            }
            #expect(now.enabled == was.enabled, "\(package.gamePath)")
        }
        #expect(try await core.excludeDisabledMods() == [])
    }

    @Test("in simple mode, applying, matching flags and excluding a switched-off mod settle: applying the Current playset again changes nothing")
    func simpleModeSettles() async throws {
        let copy = try TemporaryFixtures()
        var roots = copy.roots
        roots.appStorage = copy.folder.appending(path: "AppStorage", directoryHint: .isDirectory)
        // Yo is the Current playset. One of its entries is stored switched off.
        try copy.editPlayset("Yo") { playset in
            var mods = playset.mods
            mods[0]["Enabled"] = false
            playset.mods = mods
        }
        let core = Core.open(roots: roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        core.setEnabledFollowsIncluded(true)

        _ = try await core.apply(playsetNamed: "Yo")
        try await core.matchEnabledToIncluded()
        #expect(await core.applyPreview(ofPlaysetNamed: "Yo")?.changesNothing == true)

        // The player switches an included mod off, as the game would, with simple mode off.
        let yo = try #require(await core.playsets().playsets.first { $0.name == "Yo" })
        let library = await core.library()
        let target = try #require(library.packages.first { package in
            package.mod != nil && !package.isRequired && yo.mods.contains { $0.package == package.id && $0.isEnabled }
        })
        core.setEnabledFollowsIncluded(false)
        _ = try await core.editPlayset(named: "Yo", [.setModEnabled(target.id, false)])
        core.setEnabledFollowsIncluded(true)

        #expect(try await core.excludeDisabledMods().contains(target.gamePath))
        #expect(await core.gameSideFiles().modState(at: target.gamePath).isIncluded == false)
        #expect(await core.applyPreview(ofPlaysetNamed: "Yo")?.changesNothing == true)
        #expect(await core.playsets().playsets.first { $0.name == "Yo" }?.mods.contains { $0.package == target.id } == false)
    }

    /// The golden: Wine Skyve's `userGameState.cgs` as its launcher wrote it with
    /// AdvancedIncludeEnable off, every mod's flag set to whether it is included, before the
    /// game started. Skyve's launch writes nothing else in the Game data folder.
    @Test(
        "a launch in simple mode writes the same userGameState.cgs as Wine Skyve",
        .disabled("Pending: Goldens/2026-11-29/simple-mode-launch/{before,after}, Wine Skyve's userGameState.cgs after a launch with AdvancedIncludeEnable off")
    )
    func matchesWineSkyveLaunchBytes() async throws {
        let before = GoldenRun.files(of: "simple-mode-launch/before", run: GoldenRun.operationsRun)
        let skyve = GoldenRun.files(of: "simple-mode-launch/after", run: GoldenRun.operationsRun)
        #expect(skyve.keys.filter { skyve[$0] != before[$0] } == ["userGameState.cgs"])

        let run = try GoldenRun(before: "simple-mode-launch/before", run: GoldenRun.operationsRun)
        let core = run.core()
        core.setEnabledFollowsIncluded(true)
        _ = try await core.matchEnabledToIncluded()

        let ours = run.files()
        for file in Set(ours.keys).union(skyve.keys).sorted() {
            #expect(ours[file] == skyve[file], "\(file)")
        }
    }

    @Test("in Read-only mode neither write changes a file")
    func refusedInReadOnlyMode() async throws {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .refusing)
        let settings = try Data(contentsOf: copy.url("GameData/userGameState.cgs"))
        let modConfig = try Data(contentsOf: copy.url("GameData/Skyve/ModConfig.xml"))

        await #expect(throws: WriteFailure.refused(.readOnlyModeOn)) { try await core.matchEnabledToIncluded() }
        await #expect(throws: WriteFailure.refused(.readOnlyModeOn)) { try await core.excludeDisabledMods() }

        #expect(try Data(contentsOf: copy.url("GameData/userGameState.cgs")) == settings)
        #expect(try Data(contentsOf: copy.url("GameData/Skyve/ModConfig.xml")) == modConfig)
    }

    @Test("reads Wine Skyve's AdvancedIncludeEnable setting from its bottle")
    func readsWineSkyveSetting() throws {
        let committed = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())
        #expect(committed.wineSkyveKeepsIncludedAndEnabledApart() == true)

        let copy = try TemporaryFixtures()
        let settings = "CrossOver/Bottles/Skyve/drive_c/users/crossover/AppData/Local/Skyve-CS1/SessionSettings.json"
        try copy.write(#"{"UserSettings": {"AdvancedIncludeEnable": false}}"#, to: settings)
        #expect(Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).wineSkyveKeepsIncludedAndEnabledApart() == false)
        try copy.remove(settings)
        #expect(Core.open(roots: copy.roots, processProbe: FakeProcessProbe()).wineSkyveKeepsIncludedAndEnabledApart() == nil)
    }
}
