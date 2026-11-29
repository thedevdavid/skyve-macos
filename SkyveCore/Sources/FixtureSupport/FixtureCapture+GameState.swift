import Foundation
import SkyveCore

extension FixtureCapture {
    /// How many entries of each kind that no test needs are kept, so the trimmed file still has
    /// the real structure.
    static let gameStateSampleSize = 16

    /// The only string entries copied: Workshop asset metadata. Everything else, such as the
    /// Paradox account session ids, stays out.
    static let keptStringSuffixes = [".author", ".authorID", ".title"]

    /// Paradox account state, such as `pdxLoginUsed` and `pdx_acc_linked`. Never copied.
    static let accountKeyPrefix = "pdx"

    /// Captures `userGameState.cgs`, trimmed to the captured items.
    ///
    /// - Every `.enabled` key is recomputed for the mod's rewritten path. Keys are kept for the
    ///   captured Workshop items, the local mods and the game's own mods.
    /// - Keys that match no mod folder can't be recomputed and are reported.
    /// - Other entries are trimmed to a small sample, and strings are sanitised.
    func captureGameState(into output: URL, from gameData: URL, workshopIDs: [String], report: inout CaptureReport) throws {
        let destination = "\(FixtureLayout.gameData)/\(GameSideFile.userGameState.relativePath)"
        guard let data = try? Data(contentsOf: gameData.appending(path: GameSideFile.userGameState.relativePath)) else {
            report.missing.append(destination)
            return
        }
        let state: SettingsFile
        do {
            state = try SettingsFile(bytes: data)
        } catch {
            report.pending.append(PendingStep(file: destination, reason: "It could not be read: \(error)"))
            return
        }

        let kept = try keptModPaths(workshopIDs: workshopIDs)
        let known = Dictionary(try knownModPaths(modConfigIn: gameData).map { (EnabledKey.forMod(at: $0), $0) }) { first, _ in first }

        var captured = SettingsFile(version: state.version)
        captured.ints = state.ints
        captured.floats = state.floats
        captured.inputKeys = state.inputKeys
        captured.longs = Array(state.longs.prefix(Self.gameStateSampleSize))

        var otherBools = 0
        for entry in state.bools {
            let key = entry.key.text
            if key.hasSuffix(".enabled") {
                guard let path = known[key] else {
                    report.unmatchedEnabledKeys.append(key)
                    continue
                }
                guard kept.contains(path) else { continue }
                let rekeyed = EnabledKey.forMod(at: sanitised(text: path))
                captured.bools.append(.init(key: SettingsString(rekeyed), value: entry.value))
            } else if otherBools < Self.gameStateSampleSize, !key.hasPrefix(Self.accountKeyPrefix) {
                captured.bools.append(entry)
                otherBools += 1
            }
        }

        captured.strings = state.strings
            .filter { entry in Self.keptStringSuffixes.contains { entry.key.text.hasSuffix($0) } }
            .prefix(Self.gameStateSampleSize)
            .map { .init(key: SettingsString(sanitised(text: $0.key.text)), value: SettingsString(sanitised(text: $0.value.text))) }

        let url = output.appending(path: destination)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try captured.bytes.write(to: url)
        report.copied.append(destination)
    }

    /// The mod paths whose `.enabled` keys are kept: the captured Workshop items, every local
    /// mod and every game mod.
    private func keptModPaths(workshopIDs: [String]) throws -> Set<String> {
        let workshop = workshopIDs.map { Self.gamePath(live.workshop.appending(path: $0, directoryHint: .isDirectory)) }
        return Set(workshop + (try subfolderPaths(of: localModsFolder)) + (try subfolderPaths(of: gameModsFolder)))
    }

    /// Every mod path the game could have written a key for: all Workshop items, local mods,
    /// game mods, and the paths in `ModConfig.xml`.
    private func knownModPaths(modConfigIn gameData: URL) throws -> [String] {
        let modConfig = gameData.appending(path: GameSideFile.modConfig.relativePath)
        let configured = (try? ModConfig(document: Data(contentsOf: modConfig)))?.entries.map(\.path) ?? []
        return try subfolderPaths(of: live.workshop)
            + subfolderPaths(of: localModsFolder)
            + subfolderPaths(of: gameModsFolder)
            + configured
    }

    var localModsFolder: URL {
        live.gameData.appending(path: "Addons/Mods", directoryHint: .isDirectory)
    }

    var gameModsFolder: URL {
        live.gameInstall.appending(path: "Cities.app/Contents/Resources/Files/Mods", directoryHint: .isDirectory)
    }

    private func subfolderPaths(of folder: URL) throws -> [String] {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
            // Built from the folder as given: the listing may resolve symlinks such as
            // `/var` → `/private/var`, which would change the hashed string.
            .map { Self.gamePath(folder.appending(path: $0.lastPathComponent, directoryHint: .isDirectory)) }
    }

    /// A folder's path as the game builds it: absolute, with no trailing slash.
    private static func gamePath(_ url: URL) -> String {
        var path = url.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }
}
