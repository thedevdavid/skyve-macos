import Foundation
import Observation
import OSLog
import SkyveCore

/// The Workshop updates section's state: the **Out of date** packages and the
/// **Subscription queue**, read from local files, plus Steam's public item details.
///
/// One model per run, so Steam is asked once per launch (the first time the section opens)
/// and again only when the player presses Refresh. Nothing runs on a timer.
@Observable
final class WorkshopUpdatesModel {
    let core: Core

    private(set) var updates: WorkshopUpdates?
    /// The **Subscription queue**, read on its own so a package's inspector needn't read
    /// every Workshop folder.
    private(set) var queue: SubscriptionQueue?
    /// The last queue change that failed, and why, until the next one succeeds.
    private(set) var queueFailure: (ids: [WorkshopID], message: String)?
    private(set) var isRefreshing = false
    private(set) var refreshError: String?
    private(set) var commandError: String?

    @ObservationIgnored private var askedSteamThisLaunch = false
    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "WorkshopUpdates")

    private init(core: Core) {
        self.core = core
    }

    private static var models: [Roots: WorkshopUpdatesModel] = [:]

    /// The one model for the core's roots, kept for the whole run.
    static func shared(for core: Core) -> WorkshopUpdatesModel {
        if let model = models[core.roots] { return model }
        let model = WorkshopUpdatesModel(core: core)
        models[core.roots] = model
        return model
    }

    /// Reads the local files and the saved item details again. Asks Steam the first time in
    /// each launch, in a task of the model's own, so a reload or leaving the section doesn't
    /// cancel it.
    func reload() async {
        let updates = await core.workshopUpdates()
        if self.updates != updates { self.updates = updates }
        if queue != updates.queue { queue = updates.queue }
        if !askedSteamThisLaunch {
            askedSteamThisLaunch = true
            Task { await refresh() }
        }
    }

    /// Asks Steam's public Web API for the installed items' details.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let updates = try await core.refreshWorkshopUpdates(using: AppSetup.current.steamClient)
            if self.updates != updates { self.updates = updates }
            refreshError = nil
        } catch {
            log.error("Workshop details refresh failed: \(error.localizedDescription, privacy: .public)")
            refreshError = error.localizedDescription
        }
    }

    /// Reads the **Subscription queue** again.
    func reloadQueue() {
        let queue = core.subscriptionQueue()
        if self.queue != queue { self.queue = queue }
    }

    /// Makes a change to the **Subscription queue** the player asked for, then starts the
    /// downloads of the items it subscribes to. An id already queued for the same change is
    /// taken back out, as in Skyve, unless `keepingQueued`.
    func change(_ change: SubscriptionQueueChange, keepingQueued: Bool = false) async {
        do {
            let outcome = try await core.changeSubscriptionQueue(change, keepingQueued: keepingQueued)
            queueFailure = nil
            if queue != outcome.queue { queue = outcome.queue }
            if !outcome.downloads.isEmpty { await run(outcome.downloads) }
            if case .unsubscribe(let ids) = change, PackageCleanupSetting.ForceDownloadAndDelete.isOn {
                await moveToTrash(unsubscribing: ids)
            }
        } catch {
            log.error("Subscription queue change failed: \(error.message, privacy: .public)")
            queueFailure = (change.ids, error.message)
        }
    }

    /// Skyve's ForceDownloadAndDeleteAsSoonAsRequested: the folders of the items just queued to
    /// unsubscribe from move to the Trash at once.
    private func moveToTrash(unsubscribing ids: [WorkshopID]) async {
        do {
            let outcome = try await core.moveUnsubscribingToTrash(ids, trash: AppSetup.current.trash)
            if let left = outcome.failed.first {
                queueFailure = (ids, "Queued to unsubscribe, but \(left.item.lastPathComponent) stays: \(left.reason)")
            }
        } catch {
            log.error("Moving unsubscribed folders failed: \(error.message, privacy: .public)")
            queueFailure = (ids, "Queued to unsubscribe, but the folders stay: \(error.message)")
        }
    }

    /// Runs Steam commands the player asked for.
    func run(_ commands: [WorkshopSteamCommand]) async {
        do {
            try await WorkshopSteamCommand.run(commands)
            commandError = nil
        } catch {
            log.error("Steam command failed: \(error.description, privacy: .public)")
            commandError = error.description
        }
    }
}
