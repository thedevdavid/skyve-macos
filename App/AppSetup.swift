import Foundation
import SkyveCore

/// What the app opens the core on, and the Steam Web API client and Trash its models use.
///
/// A normal run uses the live folders, the real process table and Steam. A Debug run can use a
/// fixtures folder instead (``FixtureSetup``), as the screenshot run does.
struct AppSetup: Sendable {
    var roots: Roots
    var processProbe: any ProcessProbe
    var steamClient: any SteamHTTPClient
    /// The folders chosen in Settings that the roots were opened with.
    var folderOverrides = FolderOverrides()
    /// Where a cleanup moves what it removes.
    var trash: any Trash = SystemTrash()

    static let current: AppSetup = {
        #if DEBUG
        if let fixtures = FixtureSetup.requestedFolder { return FixtureSetup.setup(in: fixtures) }
        #endif
        return AppSetup(
            roots: .discover(home: FileManager.default.homeDirectoryForCurrentUser, overrides: FolderOverrideSetting.overrides),
            processProbe: SystemProcessProbe(),
            steamClient: URLSessionSteamClient(),
            folderOverrides: FolderOverrideSetting.overrides
        )
    }()
}
