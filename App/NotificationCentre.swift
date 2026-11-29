import Observation
import SkyveCore

/// The dashboard's notification centre: new and updated **Packages** since the app last ran,
/// more than one copy of the **Companion mod** or the Load Order Tool's mods, the
/// Companion mod's missing asset cache, and the app's own update for a week after its build.
///
/// The packages since the last run are compared once, with the first library read, as Skyve
/// does at its start. The others follow the library and the **Skyve folder**. Read
/// notifications stay hidden until the app quits.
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
        var sinceLastSession: PackagesSinceLastSession?
        for await (library, _) in Observations({ (model.library, model.previewRevision) }) {
            guard let library else { continue }
            if sinceLastSession == nil {
                sinceLastSession = await core.takePackagesSinceLastSession(in: library)
            }
            var found: [AppNotification] = []
            if let sinceLastSession {
                if !sinceLastSession.new.isEmpty { found.append(.newPackages(sinceLastSession.new)) }
                if !sinceLastSession.updated.isEmpty { found.append(.updatedPackages(sinceLastSession.updated)) }
            }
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
