import Foundation
import Synchronization

/// Skyve's simple mode, which it runs while its AdvancedIncludeEnable setting is off: a
/// **Mod** is **Enabled** exactly when it is **Included**. The app keeps the two apart unless
/// the player turns this mode on, and these are the two writes the mode adds, as Skyve makes
/// them.
extension Core {
    /// Turns Skyve's simple mode on or off for every copy of this core: while it is on, every
    /// **Apply** writes each **Included** mod **Enabled**.
    public func setEnabledFollowsIncluded(_ isOn: Bool) {
        writeGate.enabledFollowsIncluded.set(isOn)
    }

    /// Before a launch: sets every installed **Mod**'s `.enabled` flag to whether it is
    /// **Included**, as Skyve's launcher does. Like Skyve, it gives every mod a flag, so a mod
    /// with none gets one. `userGameState.cgs` is rewritten only when a flag changes, and an
    /// unreadable one is left alone. Returns the game paths of the mods whose flag changed.
    @discardableResult
    public func matchEnabledToIncluded() async throws(WriteFailure) -> [String] {
        try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await matchEnabledToIncludedNow() }
        }.get()
    }

    /// After the game has run, and when the app starts: excludes every **Included** **Mod**
    /// that isn't **Enabled**, as Skyve does when it starts, so a mod switched off in the game
    /// stays off. **Required mods** are left alone, since Skyve keeps them included.
    /// `ModConfig.xml` is written only when a mod changes, and an unreadable one is left alone.
    /// The excluded mods then leave the **Current playset** too, so applying it again doesn't
    /// include them back. Returns the game paths of the mods it excluded.
    @discardableResult
    public func excludeDisabledMods() async throws(WriteFailure) -> [String] {
        let excluded = try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await excludeDisabledModsNow() }
        }.get()
        guard !excluded.isEmpty, let current = PlaysetsReader.currentPlaysetName(in: roots) else { return excluded.map(\.gamePath) }
        do {
            _ = try await editPlayset(named: current, excluded.map { .setModIncluded($0.id, false) })
        } catch .write(let failure) {
            throw failure
        } catch {
            // A Current playset with no file, or one that can't be read, has nothing to update.
        }
        return excluded.map(\.gamePath)
    }

    /// Whether Wine Skyve keeps **Included** and **Enabled** apart (its AdvancedIncludeEnable
    /// setting), from the first CrossOver bottle whose `SessionSettings.json` says, sorted by
    /// bottle and user; `nil` when none does.
    public func wineSkyveKeepsIncludedAndEnabledApart() -> Bool? {
        guard let bottles = roots.crossOverBottles else { return nil }
        for settings in WineSkyveSessions.settingsFiles(in: bottles) {
            guard let data = FileManager.default.contents(atPath: settings.file.path(percentEncoded: false)),
                  let document = try? NewtonsoftJSON(parsing: data),
                  case .bool(let apart)? = document["UserSettings"]?["AdvancedIncludeEnable"]
            else { continue }
            return apart
        }
        return nil
    }

    private func matchEnabledToIncludedNow() async throws(WriteFailure) -> [String] {
        let files = await gameSideFiles()
        guard !files.problems.contains(where: { $0.file == .userGameState }) else { return [] }
        var settings = files.settings ?? SettingsFile(version: 3)
        var changed: [String] = []
        for package in await installedMods() {
            let isIncluded = files.modState(at: package.gamePath).isIncluded
            let key = SettingsString(EnabledKey.forMod(at: package.gamePath))
            if let index = settings.bools.firstIndex(where: { $0.key == key }) {
                guard settings.bools[index].value != isIncluded else { continue }
                settings.bools[index].value = isIncluded
            } else {
                settings.bools.append(SettingsFile.Entry(key: key, value: isIncluded))
            }
            changed.append(package.gamePath)
        }
        guard !changed.isEmpty else { return [] }
        try await write(settings.bytes, to: .userGameState)
        return changed
    }

    private func excludeDisabledModsNow() async throws(WriteFailure) -> [Package] {
        let files = await gameSideFiles()
        guard !files.problems.contains(where: { $0.file == .modConfig }) else { return [] }
        var config = files.modConfig ?? ModConfig()
        var changed: [Package] = []
        for package in await installedMods() where !package.isRequired {
            let state = files.modState(at: package.gamePath)
            guard state.isIncluded, !state.enabled.isEnabled else { continue }
            let key = GamePathComparison.key(package.gamePath)
            if let index = config.entries.firstIndex(where: { GamePathComparison.key($0.path) == key }) {
                config.entries[index].isExcluded = true
            } else {
                config.entries.append(ModConfig.Entry(isExcluded: true, loadOrder: 0, path: package.gamePath))
            }
            changed.append(package)
        }
        guard !changed.isEmpty else { return [] }
        try await write(config.document, to: .modConfig)
        return changed
    }

    /// Every installed package with a **Mod**, in Skyve's order.
    private func installedMods() async -> [Package] {
        GamePathComparison.sortedInSkyveOrder(await library().packages.filter { $0.mod != nil }, by: \.gamePath)
    }

    private func write(_ bytes: Data, to file: GameSideFile) async throws(WriteFailure) {
        let url = roots.gameData.appending(path: file.relativePath)
        let existing = try? Data(contentsOf: url)
        try await writeGate.write([PlannedWrite(file: url, write: FileWrite(existing: existing, new: bytes))], probe: processProbe, whileGameRuns: false)
    }
}

/// Whether Skyve's simple mode is on, shared by every copy of one core.
final class EnabledFollowsIncludedSwitch: Sendable {
    private let value = Mutex(false)

    var isOn: Bool { value.withLock { $0 } }

    func set(_ isOn: Bool) {
        value.withLock { $0 = isOn }
    }
}
