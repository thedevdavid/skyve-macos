import Observation
import SkyveCore

/// The dashboard's notification centre: new and updated **Packages** since the app last ran,
/// more than one copy of the **Companion mod** or the Load Order Tool's mods, the
/// Companion mod's missing asset cache, and the app's own update for a week after its build.
///
/// The packages recorded when the app last ran are read once, at its start, and every library
/// read is compared with them, so a package Steam adds while the app runs is listed without a
/// restart. Skyve compares only at its start. The others follow the library and the **Skyve
/// folder**. Read notifications stay hidden until the app quits; a list that gains a package
/// is a new notification.
@Observable
final class NotificationCentre {
    private(set) var notifications: [AppNotification] = []
    private var read: Set<AppNotification> = []

    var unread: [AppNotification] { notifications.filter { !read.contains($0) } }

    func markAllRead() {
        read.formUnion(notifications)
    }

    /// Follows the model's library and Skyve-folder changes until the calling task is cancelled.
    func run(model: AppModel) async {
        let core = model.core
        var lastSession = core.lastSessionPackages()
        for await (library, _) in Observations({ (model.library, model.previewRevision) }) {
            guard let library else { continue }
            let sinceLastSession = await core.packagesSinceLastSession(in: library, comparedWith: &lastSession)
            var found: [AppNotification] = []
            if !sinceLastSession.new.isEmpty { found.append(.newPackages(sinceLastSession.new)) }
            if !sinceLastSession.updated.isEmpty { found.append(.updatedPackages(sinceLastSession.updated)) }
            let copies = core.companionModCopies(in: library)
            if copies.count > 1 { found.append(.companionModCopies(copies)) }
            if !core.companionAssetCacheExists() { found.append(.assetCacheMissing) }
            if let notes = ReleaseNotes.current, ReleaseNotes.isRecentBuild, !Self.isScreenshotRun { found.append(.whatsNew(notes.version)) }
            if found != notifications { notifications = found }
        }
    }
}

extension NotificationCentre {
    /// A screenshot run's builds are always new, so its pictures leave the update notice out.
    fileprivate static var isScreenshotRun: Bool {
        #if DEBUG
        ScreenshotRun.requested != nil
        #else
        false
        #endif
    }
}

enum AppNotification: Hashable {
    case newPackages([Package.ID])
    case updatedPackages([Package.ID])
    case companionModCopies([Package.ID])
    case assetCacheMissing
    /// The running version is new, for a week after its build, as Skyve's update notice.
    case whatsNew(String)
}
