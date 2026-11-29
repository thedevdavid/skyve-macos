import Foundation
import SkyveCore
import Testing

/// The Unity profiler's and Debug Mono's player swap and Debug Mono's debugger switch, on
/// private copies of the fixtures with stand-in players: the game's binary starts as the
/// normal player, with no `PlayerConnectionConfigFile`.
@Suite("Unity profiler and Debug Mono")
struct UnityProfilerTests {
    static let normal = "normal player"
    static let development = "development player"
    static let gamePlayer = "Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/MacOS/Cities"
    static let backup = "Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/MacOS/Cities.Orig"
    static let connectionConfig = "Steam/steamapps/common/Cities_Skylines/Cities.app/Contents/Resources/Data/PlayerConnectionConfigFile"
    static let debugging = "listen 4294967295 1 0"
    static let notDebugging = "listen 4294967295 0 0"

    struct Setup {
        let copy: TemporaryFixtures
        let roots: Roots

        init() throws {
            copy = try TemporaryFixtures()
            var roots = copy.roots
            roots.appStorage = copy.folder.appending(path: "AppStorage", directoryHint: .isDirectory)
            self.roots = roots
            try copy.write(UnityProfilerTests.normal, to: UnityProfilerTests.gamePlayer)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.url(UnityProfilerTests.gamePlayer).path(percentEncoded: false))
            try FileManager.default.createDirectory(at: copy.url(UnityProfilerTests.connectionConfig).deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        /// A Unity install with these two macOS 64-bit players.
        func unity(normal: String = UnityProfilerTests.normal, development: String = UnityProfilerTests.development) throws -> URL {
            let variations = "Unity.app/Contents/PlaybackEngines/MacStandaloneSupport/Variations"
            try copy.write(normal, to: "\(variations)/macosx64_nondevelopment_mono/UnityPlayer.app/Contents/MacOS/UnityPlayer")
            try copy.write(development, to: "\(variations)/macosx64_development_mono/UnityPlayer.app/Contents/MacOS/UnityPlayer")
            return copy.url("Unity.app")
        }

        func core(_ policy: WritePolicy = .allowing) -> Core {
            Core.open(roots: roots, processProbe: FakeProcessProbe(), writePolicy: policy)
        }

        func modified(_ path: String) throws -> Date? {
            try copy.url(path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }

        func exists(_ path: String) -> Bool {
            FileManager.default.fileExists(atPath: copy.url(path).path(percentEncoded: false))
        }
    }

    @Test("imports a development player only from the game's own Unity build")
    func importsOnlyTheGamesBuild() async throws {
        let setup = try Setup()
        let core = setup.core()

        await #expect(throws: DevelopmentPlayerFailure.notUnity) { try await core.importUnityDevelopmentPlayer(fromUnity: setup.copy.url("GameData")) }
        await #expect(throws: DevelopmentPlayerFailure.otherBuild) { try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity(normal: "another build")) }
        #expect(!(await core.unityDevelopmentPlayerImported()))

        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())
        #expect(await core.unityDevelopmentPlayerImported())
        #expect(core.gamePlayerState() == .normal)
    }

    @Test("swaps in the development player, backing up the normal one, and puts it back byte for byte; a repeated swap writes nothing")
    func swapsAndRestores() async throws {
        let setup = try Setup()
        let core = setup.core()
        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())

        try await core.setUpGamePlayer(unityProfiler: true, debugMono: false)
        #expect(try setup.copy.read(Self.gamePlayer) == Self.development)
        #expect(try setup.copy.read(Self.backup) == Self.normal)
        #expect(core.gamePlayerState() == .development)
        let permissions = try FileManager.default.attributesOfItem(atPath: setup.copy.url(Self.gamePlayer).path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(permissions == 0o755)

        let swapped = try setup.modified(Self.gamePlayer)
        try await core.setUpGamePlayer(unityProfiler: true, debugMono: false)
        #expect(try setup.modified(Self.gamePlayer) == swapped)

        try await core.setUpGamePlayer(unityProfiler: false, debugMono: false)
        #expect(try setup.copy.read(Self.gamePlayer) == Self.normal)
        #expect(try setup.copy.read(Self.backup) == Self.normal)
        #expect(core.gamePlayerState() == .normal)
        #expect(!setup.exists(Self.connectionConfig))
    }

    @Test("Debug Mono runs the development player with the debugger on; off, it rewrites the file with debugging off and never removes it")
    func debugMonoTurnsTheDebuggerOnAndOff() async throws {
        let setup = try Setup()
        let core = setup.core()
        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())

        try await core.setUpGamePlayer(unityProfiler: false, debugMono: true)
        #expect(try setup.copy.read(Self.gamePlayer) == Self.development)
        #expect(try setup.copy.read(Self.connectionConfig) == Self.debugging)

        let written = try setup.modified(Self.connectionConfig)
        try await core.setUpGamePlayer(unityProfiler: false, debugMono: true)
        #expect(try setup.modified(Self.connectionConfig) == written)

        // The profiler alone keeps the development player but must not leave the debugger on.
        try await core.setUpGamePlayer(unityProfiler: true, debugMono: false)
        #expect(try setup.copy.read(Self.gamePlayer) == Self.development)
        #expect(try setup.copy.read(Self.connectionConfig) == Self.notDebugging)

        try await core.setUpGamePlayer(unityProfiler: false, debugMono: false)
        #expect(try setup.copy.read(Self.gamePlayer) == Self.normal)
        #expect(try setup.copy.read(Self.connectionConfig) == Self.notDebugging)
    }

    @Test("never overwrites a PlayerConnectionConfigFile the app didn't write, and swaps nothing when it refuses")
    func leavesUnknownConnectionConfigAlone() async throws {
        let setup = try Setup()
        let core = setup.core()
        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())
        try setup.copy.write("connect 192.168.1.2", to: Self.connectionConfig)

        await #expect(throws: DevelopmentPlayerFailure.unknownConnectionConfig) { try await core.setUpGamePlayer(unityProfiler: false, debugMono: true) }
        #expect(try setup.copy.read(Self.gamePlayer) == Self.normal)

        try await core.setUpGamePlayer(unityProfiler: true, debugMono: false)
        #expect(try setup.copy.read(Self.connectionConfig) == "connect 192.168.1.2")
    }

    @Test("never overwrites a game player that is neither of the imported build's, such as after a game update")
    func leavesUnknownPlayerAlone() async throws {
        let setup = try Setup()
        let core = setup.core()
        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())
        try setup.copy.write("updated game player", to: Self.gamePlayer)

        await #expect(throws: DevelopmentPlayerFailure.unknownGamePlayer) { try await core.setUpGamePlayer(unityProfiler: true, debugMono: false) }
        try await core.setUpGamePlayer(unityProfiler: false, debugMono: false)

        #expect(try setup.copy.read(Self.gamePlayer) == "updated game player")
        #expect(!FileManager.default.fileExists(atPath: setup.copy.url(Self.backup).path(percentEncoded: false)))
    }

    @Test("in Read-only mode the swap is refused and neither the game's player nor its PlayerConnectionConfigFile is touched")
    func refusedInReadOnlyMode() async throws {
        let setup = try Setup()
        let core = setup.core(.refusing)
        try await core.importUnityDevelopmentPlayer(fromUnity: try setup.unity())

        await #expect(throws: DevelopmentPlayerFailure.write(.refused(.readOnlyModeOn))) { try await core.setUpGamePlayer(unityProfiler: false, debugMono: true) }

        #expect(try setup.copy.read(Self.gamePlayer) == Self.normal)
        #expect(!setup.exists(Self.backup))
        #expect(!setup.exists(Self.connectionConfig))
    }
}
