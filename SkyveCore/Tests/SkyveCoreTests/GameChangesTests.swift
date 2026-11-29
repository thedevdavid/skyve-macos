import FixtureSupport
import Foundation
import SkyveCore
import Testing

/// Skyve's OverrideGameChanges, on private copies of the fixtures.
@Suite("Game changes")
struct GameChangesTests {
    static let settings = "GameData/userGameState.cgs"
    static let unlistedMod = "GameData/Addons/Mods/Unlisted/Unlisted.dll"

    /// A copy whose **Current playset** is applied, then has every included mod switched on in
    /// `userGameState.cgs`, as the game's Content Manager could: the playset keeps some of them
    /// off.
    func copyWithGameChanges() async throws -> TemporaryFixtures {
        let copy = try TemporaryFixtures()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let current = try #require(await core.playsets().currentPlaysetName)
        _ = try await core.apply(playsetNamed: current)
        // A mod added after the apply, outside the playset, which the game then switches on.
        try copy.write("", to: Self.unlistedMod)
        let switchedOn = Set(try await core.matchEnabledToIncluded())
        // The game's change must reach a mod the playset includes and keeps off, or the test proves nothing.
        let library = await core.library()
        let keptOff = try #require(await core.playsets().current).mods.filter { !$0.isEnabled }
            .compactMap { $0.package.flatMap(library.package)?.gamePath }
        try #require(!switchedOn.isDisjoint(with: keptOff))
        return copy
    }

    /// Every file in the **Game data folder** but `userGameState.cgs`, with its date.
    func otherFiles(in copy: TemporaryFixtures) throws -> FolderSnapshot {
        var snapshot = try FolderSnapshot(copy.url("GameData"))
        snapshot.entries = snapshot.entries.filter { !$0.key.hasSuffix("userGameState.cgs") }
        return snapshot
    }

    @Test("writes back the Current playset's flags for the mods it includes and switches off the mods it doesn't list, touching no other file, then rewrites nothing")
    func writesBackTheCurrentPlaysetsFlags() async throws {
        let copy = try await copyWithGameChanges()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        let others = try otherFiles(in: copy)

        #expect(try await core.overrideGameChanges())

        let library = await core.library()
        let files = await core.gameSideFiles()
        let playset = try #require(await core.playsets().current)
        for entry in playset.mods {
            guard let package = entry.package.flatMap(library.package), package.mod != nil else { continue }
            let state = files.modState(at: package.gamePath)
            guard state.isIncluded else { continue }
            #expect(state.enabled.isEnabled == (entry.isEnabled || package.isRequired), "\(package.gamePath)")
        }
        let unlisted = try #require(library.packages.first { $0.relativePath == "Unlisted" })
        // Like an Apply, the override switches off a mod the Current playset doesn't list.
        #expect(files.modState(at: unlisted.gamePath).enabled == .disabled)
        #expect(try otherFiles(in: copy) == others)
        let modified = try copy.url(Self.settings).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        #expect(try await core.overrideGameChanges() == false)
        #expect(try copy.url(Self.settings).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == modified)
    }

    @Test("in simple mode, switches every mod the playset includes back on, as an Apply there does")
    func simpleMode() async throws {
        let copy = try await copyWithGameChanges()
        let core = Core.open(roots: copy.roots, processProbe: FakeProcessProbe(), writePolicy: .allowing)
        // Kept apart, the override switches off the mods the playset keeps off: in simple mode,
        // that is the game switching included mods off.
        try #require(try await core.overrideGameChanges())
        core.setEnabledFollowsIncluded(true)

        #expect(try await core.overrideGameChanges())

        let library = await core.library()
        let files = await core.gameSideFiles()
        for entry in try #require(await core.playsets().current).mods {
            guard let package = entry.package.flatMap(library.package), package.mod != nil,
                  files.modState(at: package.gamePath).isIncluded else { continue }
            #expect(files.modState(at: package.gamePath).enabled == .enabled, "\(package.gamePath)")
        }
    }

    @Test("writes nothing while a Pending apply waits, which writes the flags itself")
    func waitsForAPendingApply() async throws {
        let copy = try await copyWithGameChanges()
        let probe = FakeProcessProbe(gameRunning: true)
        var roots = copy.roots
        roots.appStorage = copy.url("AppStorage")
        let core = Core.open(roots: roots, processProbe: probe, writePolicy: .allowing)
        let current = try #require(await core.playsets().currentPlaysetName)
        guard case .pending = try await core.apply(playsetNamed: current) else { throw CancellationError() }
        probe.set(gameRunning: false, skyveRunning: false, notify: false)
        let before = try Data(contentsOf: copy.url(Self.settings))

        #expect(try await core.overrideGameChanges() == false)
        #expect(try Data(contentsOf: copy.url(Self.settings)) == before)
    }

    enum Refusal: CaseIterable, CustomTestStringConvertible {
        case readOnlyMode, skyveRunning, gameRunning
        var testDescription: String { "\(self)" }
    }

    @Test("writes nothing in Read-only mode or while Skyve.exe or the game runs", arguments: Refusal.allCases)
    func refused(_ refusal: Refusal) async throws {
        let copy = try await copyWithGameChanges()
        let probe = FakeProcessProbe(gameRunning: refusal == .gameRunning, skyveRunning: refusal == .skyveRunning)
        let core = Core.open(roots: copy.roots, processProbe: probe, writePolicy: refusal == .readOnlyMode ? .refusing : .allowing)
        let before = try Data(contentsOf: copy.url(Self.settings))

        let expected: WriteFailure = switch refusal {
        case .readOnlyMode: .refused(.readOnlyModeOn)
        case .skyveRunning: .refused(.skyveRunning)
        case .gameRunning: .gameRunning
        }
        await #expect(throws: expected) { try await core.overrideGameChanges() }
        #expect(try Data(contentsOf: copy.url(Self.settings)) == before)
    }
}
