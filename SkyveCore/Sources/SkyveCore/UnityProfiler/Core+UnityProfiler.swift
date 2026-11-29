import CryptoKit
import Foundation

/// The Unity profiler and Debug Mono launch options on macOS. Both run the game with Unity's
/// development player: the profiler connects to it, and Debug Mono turns on its Mono debugger
/// agent through the player's `PlayerConnectionConfigFile`. On the Mac the development player
/// comes from the player's own Unity 5.6.7f1, the game's exact build: the app keeps one copy in
/// its storage and never ships Unity's files. Every swap checks the game's binary by hash
/// first, so a game update or a file another tool changed is never overwritten.
public enum DevelopmentPlayerFailure: Error, Sendable, Equatable {
    /// The chosen folder has no macOS 64-bit development and normal players.
    case notUnity
    /// That Unity's normal player isn't the game's binary, so it is another Unity build.
    case otherBuild
    /// The game's binary isn't installed.
    case noGamePlayer
    /// The development player hasn't been imported.
    case notImported
    /// The game's binary is neither the normal player nor the development one, such as after a
    /// game update, so it isn't touched.
    case unknownGamePlayer
    /// The game runs the development player but there is no backup of the normal one to put back.
    case noBackup
    /// The game's `PlayerConnectionConfigFile` holds something the app didn't write, so Debug
    /// Mono doesn't overwrite it.
    case unknownConnectionConfig
    /// The app's storage couldn't be written.
    case storage(String)
    case write(WriteFailure)

    public var message: String {
        switch self {
        case .notUnity: "This isn't a Unity install with macOS 64-bit players."
        case .otherBuild: "This Unity's player isn't the game's build. Use Unity 5.6.7f1 (e80cc3114ac1)."
        case .noGamePlayer: "The game's player isn't installed."
        case .notImported: "Unity profiler or Debug Mono is on, and both need Unity 5.6.7f1's development player. Import it in Settings."
        case .unknownGamePlayer: "The game's player is neither Unity's normal nor its development player, so it isn't changed. If the game was updated, import the development player of its new Unity build."
        case .noBackup: "The game runs Unity's development player, and there is no backup of its normal player to put back."
        case .unknownConnectionConfig: "The game's PlayerConnectionConfigFile holds settings this app didn't write, so Debug Mono doesn't change it."
        case .storage(let message): "The app's storage couldn't be written: \(message)"
        case .write(let failure): failure.message
        }
    }
}

/// Which player the game's binary is.
public enum GamePlayer: Sendable, Equatable {
    case normal
    case development
    /// Neither, or nothing is imported to compare it with.
    case unknown
    case missing
}

extension Core {
    /// Imports the development player from a Unity install, `Unity.app` or a folder holding its
    /// `Contents`. Accepted only when that Unity's normal player is byte-identical to the game's
    /// binary, or to its backup while the game runs the development one. It reads and hashes
    /// both players, so it runs off the caller's actor.
    @concurrent public func importUnityDevelopmentPlayer(fromUnity unity: URL) async throws(DevelopmentPlayerFailure) {
        let variations = unity.appending(path: "Contents/PlaybackEngines/MacStandaloneSupport/Variations", directoryHint: .isDirectory)
        func player(_ variation: String) -> Data? {
            FileManager.default.contents(atPath: variations.appending(path: "\(variation)/UnityPlayer.app/Contents/MacOS/UnityPlayer").path(percentEncoded: false))
        }
        guard let normal = player("macosx64_nondevelopment_mono"), let development = player("macosx64_development_mono") else { throw .notUnity }
        guard let game = contents(of: gamePlayer) else { throw .noGamePlayer }
        let normalHash = Self.sha256(normal)
        guard Self.sha256(game) == normalHash || contents(of: gamePlayerBackup).map(Self.sha256) == normalHash else { throw .otherBuild }

        let store = DevelopmentPlayerStore(storage: roots.appStorage)
        do {
            try store.save(DevelopmentPlayerRecord(normalSHA256: normalHash, developmentSHA256: Self.sha256(development)), player: development, gate: writeGate)
        } catch {
            throw .storage(error.localizedDescription)
        }
    }

    /// Whether a development player is imported. It reads the app's storage, so it runs off the
    /// caller's actor.
    @concurrent public func unityDevelopmentPlayerImported() async -> Bool {
        DevelopmentPlayerStore(storage: roots.appStorage).record() != nil
    }

    /// Which player the game's binary is now.
    public func gamePlayerState() -> GamePlayer {
        guard let game = contents(of: gamePlayer) else { return .missing }
        guard let record = DevelopmentPlayerStore(storage: roots.appStorage).record() else { return .unknown }
        return switch Self.sha256(game) {
        case record.normalSHA256: .normal
        case record.developmentSHA256: .development
        default: .unknown
        }
    }

    /// Sets the game up for a launch with these two playset options, as Skyve does before
    /// each launch. Either option puts Unity's development player in place of the game's
    /// binary, and neither puts the normal one back. The normal player is first backed up as
    /// `Cities.Orig` next to it, as Skyve names it, and kept. Debug Mono also writes the
    /// player's `PlayerConnectionConfigFile` with debugging on, so the player starts Mono's
    /// debugger agent; with Debug Mono off an existing file is rewritten with debugging off,
    /// never removed, and none is created. Every change goes in one write, and nothing is
    /// written when the game is already set up so.
    public func setUpGamePlayer(unityProfiler: Bool, debugMono: Bool) async throws(DevelopmentPlayerFailure) {
        let writes = try playerWrites(development: unityProfiler || debugMono) + connectionConfigWrites(debugging: debugMono)
        guard !writes.isEmpty else { return }
        do {
            try await writeGate.serialWrites.run {
                await Result { () async throws(WriteFailure) in
                    try await writeGate.write(writes, probe: processProbe, whileGameRuns: false)
                }
            }.get()
        } catch {
            throw .write(error)
        }
    }

    /// The FPS Booster package when its mod is **Included** and **Enabled**, found as Skyve
    /// finds it: by its DLL named `FPS_Booster`.
    func includedFPSBooster() async -> Package.ID? {
        let files = await gameSideFiles()
        return await library().packages.first { package in
            guard let mod = package.mod,
                  URL(filePath: mod.mainDLL).deletingPathExtension().lastPathComponent == "FPS_Booster"
            else { return false }
            let state = files.modState(at: package.gamePath)
            return state.isIncluded && state.enabled.isEnabled
        }?.id
    }

    /// The writes that put the wanted player in place: none when it already is, nor when the
    /// normal one is wanted and nothing was ever imported.
    private func playerWrites(development: Bool) throws(DevelopmentPlayerFailure) -> [PlannedWrite] {
        let store = DevelopmentPlayerStore(storage: roots.appStorage)
        guard let record = store.record() else {
            if development { throw .notImported }
            return []
        }
        guard let game = contents(of: gamePlayer) else { throw .noGamePlayer }
        let gameHash = Self.sha256(game)
        let backup = contents(of: gamePlayerBackup)
        let backupIsNormal = backup.map(Self.sha256) == record.normalSHA256

        switch (development, gameHash) {
        case (true, record.developmentSHA256), (false, record.normalSHA256):
            return []
        case (true, record.normalSHA256):
            guard let player = store.player(), Self.sha256(player) == record.developmentSHA256 else { throw .notImported }
            var writes: [PlannedWrite] = []
            if !backupIsNormal {
                writes.append(PlannedWrite(file: gamePlayerBackup, write: FileWrite(existing: backup, new: game)))
            }
            writes.append(PlannedWrite(file: gamePlayer, write: .rewritten(player)))
            return writes
        case (false, record.developmentSHA256):
            guard let backup, backupIsNormal else { throw .noBackup }
            return [PlannedWrite(file: gamePlayer, write: .rewritten(backup))]
        default:
            // A player that is neither, such as after a game update, is never overwritten. When
            // the normal player is wanted, the game already runs one that isn't Unity's
            // development player, so there is nothing to undo.
            if development { throw .unknownGamePlayer }
            return []
        }
    }

    /// The write that turns the player's debugger agent on or off. A file holding anything but
    /// the two states the app writes is another tool's, so it is never overwritten: turning
    /// debugging on then throws, and turning it off leaves it.
    private func connectionConfigWrites(debugging: Bool) throws(DevelopmentPlayerFailure) -> [PlannedWrite] {
        let existing = contents(of: connectionConfig)
        let wanted = debugging ? PlayerConnectionConfig.debugging : PlayerConnectionConfig.notDebugging
        switch existing {
        case wanted:
            return []
        case nil where !debugging:
            return []
        case nil, PlayerConnectionConfig.debugging?, PlayerConnectionConfig.notDebugging?:
            return [PlannedWrite(file: connectionConfig, write: FileWrite(existing: existing, new: wanted))]
        default:
            if debugging { throw .unknownConnectionConfig }
            return []
        }
    }

    private var gamePlayer: URL {
        roots.gameInstall.appending(path: "Cities.app/Contents/MacOS/Cities")
    }

    private var gamePlayerBackup: URL {
        roots.gameInstall.appending(path: "Cities.app/Contents/MacOS/Cities.Orig")
    }

    /// Read by the development player from its data folder when it starts; the normal player
    /// never reads it.
    private var connectionConfig: URL {
        roots.gameInstall.appending(path: "Cities.app/Contents/Resources/Data/PlayerConnectionConfigFile")
    }

    private func contents(of file: URL) -> Data? {
        FileManager.default.contents(atPath: file.path(percentEncoded: false))
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
