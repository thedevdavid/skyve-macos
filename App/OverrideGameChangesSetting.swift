import Foundation
import OSLog
import SkyveCore

/// Skyve's OverrideGameChanges setting, off by default as in Skyve: on, the **Enabled** flags the
/// game changed during a session are written back to the **Current playset**'s once the game
/// has quit, instead of being kept.
enum OverrideGameChangesSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under.
    static let key = "OverrideGameChanges"
    private static let log = Logger(subsystem: "skyve-macos", category: "OverrideGameChanges")

    /// After a game session the app saw end: writes the Current playset's flags back when the
    /// setting is on, else keeps the game's changes, excluding in simple mode the mods the game
    /// switched off. The two never both run, so the game's change can't win over the override.
    static func afterGameSession(core: Core) async {
        guard isOn else {
            await IncludedEnabledSetting.excludeDisabledMods(core: core)
            return
        }
        do {
            if try await core.overrideGameChanges() { log.notice("Wrote back the Current playset's flags the game changed") }
        } catch {
            log.notice("Writing back the game's flag changes refused: \(error.message, privacy: .public)")
        }
    }
}
