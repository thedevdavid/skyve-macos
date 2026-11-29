import Foundation
import SkyveCore

/// The **Read-only mode** setting, the one place the app's ``WritePolicy`` comes from. It is
/// off by default, so the app writes; on, every write to the game's and Skyve's files is
/// refused.
enum ReadOnlyModeSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under.
    static let key = "ReadOnlyMode"

    static func policy(readOnly: Bool) -> WritePolicy {
        readOnly ? .refusing : .allowing
    }

    /// The policy the app opens the core with. A Debug run on a fixtures copy (such as the
    /// screenshots) always allows, so it doesn't depend on the player's setting; a screenshot run of
    /// the live folders always refuses, since it only looks.
    static var launchPolicy: WritePolicy {
        #if DEBUG
        if FixtureSetup.requestedFolder != nil { return .allowing }
        if ScreenshotRun.requested != nil { return .refusing }
        #endif
        return policy(readOnly: isOn)
    }
}
