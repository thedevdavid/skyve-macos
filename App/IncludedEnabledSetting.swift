import Foundation
import OSLog
import SkyveCore

/// Whether the app keeps a **Mod**'s **Included** and **Enabled** states apart, as Skyve does
/// with its AdvancedIncludeEnable setting on. Off is Skyve's simple mode: a mod is **Enabled**
/// exactly when it is **Included**. The first start copies Wine Skyve's setting, or Skyve's
/// default, simple mode, when no bottle has one; after that Settings changes it.
enum IncludedEnabledSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under: `true` keeps the two apart.
    static let key = "KeepIncludedAndEnabledApart"
    /// Set once the app has started in simple mode, so the first start excludes nothing, as
    /// Skyve's first start doesn't.
    private enum StartedBefore: OnOffSetting {
        static let key = "IncludedEnabledStartedBefore"
    }
    private static let log = Logger(subsystem: "skyve-macos", category: "IncludedEnabled")
    /// The app's very first start in simple mode is still running: Skyve excludes nothing on
    /// its first run, after a game session either.
    @MainActor private static var isFirstSession = false

    /// Copies Wine Skyve's setting the first time the app starts, and tells the core.
    static func settle(core: Core) {
        if !isStored {
            isOn = core.wineSkyveKeepsIncludedAndEnabledApart() ?? false
        }
        core.setEnabledFollowsIncluded(!isOn)
    }

    /// At start, in simple mode: excludes the included mods that are switched off, except on
    /// the first start.
    @MainActor static func excludeDisabledModsAtStart(core: Core) async {
        guard !isOn else { return }
        guard StartedBefore.isOn else {
            StartedBefore.isOn = true
            isFirstSession = true
            return
        }
        await excludeDisabledMods(core: core)
    }

    /// After the game has run, in simple mode: excludes the mods switched off in the game.
    @MainActor static func excludeDisabledMods(core: Core) async {
        guard !isOn, !isFirstSession else { return }
        do {
            let excluded = try await core.excludeDisabledMods()
            if !excluded.isEmpty { log.notice("Excluded \(excluded.count) mods that are switched off") }
        } catch {
            log.notice("Excluding switched-off mods refused: \(error.message, privacy: .public)")
        }
    }

    /// Before a launch, in simple mode: switches every mod on or off to match whether it is
    /// included. A refusal, such as in **Read-only mode**, doesn't stop the launch, as in Skyve.
    static func matchEnabledToIncluded(core: Core) async {
        guard !isOn else { return }
        do {
            try await core.matchEnabledToIncluded()
        } catch {
            log.notice("Matching mods' flags to inclusion refused: \(error.message, privacy: .public)")
        }
    }
}
