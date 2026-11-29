import FixtureSupport
import Foundation
import SkyveCore
import Testing

@Suite("Game-side files")
struct GameSideFilesTests {
    static let workshop = "/Users/fixture/Library/Application Support/Steam/steamapps/workshop/content/255710"
    static let localMods = "/Users/fixture/Library/Application Support/Colossal Order/Cities_Skylines/Addons/Mods"
    static let gameMods = "/Users/fixture/Library/Application Support/Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/Resources/Files/Mods"

    let core = Core.open(roots: FixtureLayout.roots(in: FixtureLayout.committedFolder), processProbe: FakeProcessProbe())

    // MARK: Round trip

    /// For `userGameState.cgs` this is only a self-check: the capture tool produced the fixture
    /// with this app's writer, because its keys had to be recomputed. The byte-exact proof for
    /// the game's own `.cgs` is the live suite; ``readsAVersion3FileAsSkyveWritesIt`` checks the
    /// format and hash against independent bytes.
    @Test("writes every Game-side file back to identical bytes, so none would be rewritten")
    func roundTripIsByteIdentical() async {
        let files = await core.gameSideFiles()
        #expect(files.problems.isEmpty)
        for file in GameSideFile.allCases {
            #expect(files.roundTrip[file] == .unchanged, "\(file)")
        }
    }

    @Test("rewrites a file whose bytes would change, as Skyve writes it with CRLF line endings")
    func rewritesChangedFile() async throws {
        let copy = try GameDataCopy()
        let skyveBytes = try copy.data(.modConfig)
        try copy.write(.modConfig, Data(String(decoding: skyveBytes, as: UTF8.self).replacing("\r\n", with: "\n").utf8))

        let files = await copy.core.gameSideFiles()
        #expect(files.roundTrip[.modConfig] == .rewritten(skyveBytes))
    }

    @Test("leaves DlcConfig.xml alone whether the game last wrote it with LF or CRLF")
    func keepsDlcConfigLineEndings() async throws {
        let copy = try GameDataCopy()
        let lf = try copy.data(.dlcConfig)
        #expect(lf.firstRange(of: Data("\r\n".utf8)) == nil, "the game writes DlcConfig.xml with LF")
        try copy.write(.dlcConfig, Data(String(decoding: lf, as: UTF8.self).replacing("\n", with: "\r\n").utf8))

        let files = await copy.core.gameSideFiles()
        #expect(files.roundTrip[.dlcConfig] == .unchanged)
    }

    // MARK: Mods

    /// Independent of this app's writer and hash: the bytes are written out by hand, and the
    /// key's hash is Java's `"Hello World".hashCode()`, the same `h * 31 + c` hash.
    @Test("reads a version 3 userGameState.cgs as Skyve writes it, with the game's .enabled key")
    func readsAVersion3FileAsSkyveWritesIt() async throws {
        let key = Array("Hello World-862545276.enabled".utf8)
        var bytes: [UInt8] = Array("CGSF".utf8) + [0x03, 0x00]
        bytes += [0, 0, 0, 0]                                   // ints
        bytes += [1, 0, 0, 0, UInt8(key.count)] + key + [1]     // bools: one key, true
        bytes += [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]           // floats, strings, input keys
        let copy = try GameDataCopy()
        try copy.write(.userGameState, Data(bytes))

        let files = await copy.core.gameSideFiles()
        #expect(files.problems.isEmpty)
        #expect(files.modState(at: "Hello World").enabled == .enabled)
        #expect(files.roundTrip[.userGameState] == .unchanged)
    }

    @Test("reports the Required mods as Included and Enabled")
    func requiredModsAreOn() async {
        let files = await core.gameSideFiles()
        for id in ["2040656402", "2041457644", "2881031511"] {
            let mod = files.modState(at: "\(Self.workshop)/\(id)")
            #expect(mod.isIncluded && mod.enabled == .enabled, "\(id)")
        }
    }

    @Test("finds each Workshop, local and game mod's .enabled flag from its path, an explicit false as disabled")
    func readsEachModsEnabledFlag() async {
        let files = await core.gameSideFiles()
        let flags = Dictionary(uniqueKeysWithValues: files.mods.map { ($0.path, $0.enabled) })

        #expect(flags["\(Self.workshop)/2810000000"] == .enabled)
        #expect(flags["\(Self.localMods)/Cupertino"] == .enabled)
        #expect(flags["\(Self.localMods)/LocalLights"] == .disabled)
        #expect(flags["\(Self.gameMods)/HardMode"] == .disabled)
    }

    @Test("reports a mod with no .enabled flag as no-flag, not disabled", arguments: ["2060000000", "841000000"])
    func modWithoutFlagIsNoFlag(id: String) async {
        let files = await core.gameSideFiles()
        #expect(files.modState(at: "\(Self.workshop)/\(id)").enabled == .noFlag)
        #expect(files.mods.contains { $0.path == "\(Self.workshop)/\(id)" && $0.enabled == .noFlag })
    }

    // MARK: Assets

    @Test("Phantom exclusions exclude nothing, while a single-slash entry excludes its Asset, even beside a phantom twin")
    func phantomExclusionsExcludeNothing() async {
        let files = await core.gameSideFiles()
        let phantoms = files.phantomExclusions.filter { $0.contains("255710//2102000000/") }
        #expect(phantoms.count == 13)
        #expect(files.phantomExclusions.allSatisfy { $0.contains("//") })
        #expect(files.excludedAssets.allSatisfy { !$0.contains("//") })

        for phantom in phantoms {
            #expect(files.isAssetIncluded(at: phantom.replacing("255710//", with: "255710/")))
        }

        let excluded = "\(Self.workshop)/3520000000/Sample Asset 018.crp"
        #expect(!files.isAssetIncluded(at: excluded))
        #expect(!files.isAssetIncluded(at: excluded.replacing("/", with: "\\")))
        #expect(files.isAssetIncluded(at: "\(Self.workshop)/3520000000/Not_Excluded.crp"))

        let twinned = files.excludedAssets.filter { $0.contains("/255710/3810000000/") }
        #expect(!twinned.isEmpty)
        #expect(files.phantomExclusions.contains { $0.contains("/255710//3810000000/") })
        #expect(twinned.allSatisfy { !files.isAssetIncluded(at: $0) })
    }

    // MARK: Missing and malformed files

    @Test("reads missing Game-side files as empty, without a problem")
    func missingFilesAreNormal() async throws {
        let copy = try GameDataCopy()
        for file in GameSideFile.allCases {
            try FileManager.default.removeItem(at: copy.url(file))
        }

        let files = await copy.core.gameSideFiles()
        #expect(files.problems.isEmpty)
        #expect(files.roundTrip.isEmpty)
        #expect(files.mods.isEmpty)
        let mod = files.modState(at: "\(Self.workshop)/2040656402")
        #expect(mod.isIncluded && mod.loadOrder == 0 && mod.enabled == .noFlag)
    }

    @Test("names each malformed Game-side file and still reads the others")
    func malformedFilesAreNamed() async throws {
        let copy = try GameDataCopy()
        let cgs = try copy.data(.userGameState)
        try copy.write(.userGameState, cgs.prefix(cgs.count - 3))
        try copy.write(.assetConfig, Data("<AssetConfig><ExcludedAssets>".utf8))

        let files = await copy.core.gameSideFiles()
        #expect(files.problems.map(\.file) == [.userGameState, .assetConfig])
        #expect(files.problems.allSatisfy { $0.description.hasPrefix("\($0.file) could not be read: ") })
        #expect(files.roundTrip[.modConfig] == .unchanged)
        #expect(files.modState(at: "\(Self.workshop)/2040656402").enabled == .noFlag)
    }
}

/// A temporary copy of the fixture **Game data folder**, for tests that change a file.
private final class GameDataCopy {
    let folder: URL
    let core: Core

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "skyve-game-state-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: FixtureLayout.committedFolder.appending(path: FixtureLayout.gameData, directoryHint: .isDirectory),
            to: folder.appending(path: FixtureLayout.gameData, directoryHint: .isDirectory)
        )
        core = Core.open(roots: FixtureLayout.roots(in: folder), processProbe: FakeProcessProbe())
    }

    func url(_ file: GameSideFile) -> URL {
        folder.appending(path: FixtureLayout.gameData).appending(path: file.relativePath)
    }

    func data(_ file: GameSideFile) throws -> Data {
        try Data(contentsOf: url(file))
    }

    func write(_ file: GameSideFile, _ data: Data) throws {
        try data.write(to: url(file))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }
}
