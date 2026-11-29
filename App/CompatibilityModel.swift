import Foundation
import Observation
import OSLog
import SkyveCore

/// The **Compatibility report** the window shows, and the snapshot it comes from.
///
/// It is rebuilt from the library and playsets ``AppModel`` already read, so it never scans
/// the library itself. The first time it runs with no snapshot, it imports one if a bottle has Wine
/// Skyve's data; after that, importing again is the player's choice.
@Observable
final class CompatibilityModel {
    let core: Core

    private(set) var snapshot: CompatibilitySnapshotState
    private(set) var catalogues: [WineSkyveCatalogue] = []
    private(set) var report: CompatibilityReport? { didSet { refreshListing() } }
    /// What the list shows of ``report``.
    var filter = CompatibilityListFilter() { didSet { refreshListing() } }
    /// The list's selected items, which the Actions menu acts on.
    var selection: Set<CompatibilityItem.ID> = []
    /// The report's items as ``filter`` shows them, derived when either changes.
    private(set) var listing: CompatibilityListing?
    /// The last import or Steam refresh that failed, as the app shows it.
    private(set) var problem: String?
    private(set) var isRefreshingSteam = false
    /// Whether report actions are being written.
    private(set) var isPerforming = false
    /// The last report action that failed, or what it couldn't finish, as the app shows it.
    private(set) var actionProblem: String?
    var scope: CompatibilityScope = .currentPlayset
    /// Another player's report, shown in place of the player's own until they go back. It is
    /// kept apart from ``report``, so badges and the Dashboard never show its severities, and
    /// only while the app runs.
    private(set) var otherReport: ImportedCompatibilityReport?
    /// Why the last report chosen couldn't be read.
    private(set) var otherReportProblem: String?

    @ObservationIgnored private var inputs: (library: Library, playsets: Playsets)?
    @ObservationIgnored private var triedFirstImport = false
    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "Compatibility")

    init(core: Core) {
        self.core = core
        snapshot = core.compatibilitySnapshot()
    }

    /// Rebuilds the report for a new library or playsets.
    func update(library: Library, playsets: Playsets) async {
        inputs = (library, playsets)
        if !triedFirstImport {
            triedFirstImport = true
            catalogues = core.wineSkyveCatalogues()
            if snapshot == .notImported, !catalogues.isEmpty {
                importSnapshot()
            }
        }
        await rebuild()
    }

    /// Rebuilds the report for the chosen ``scope`` and the player's compatibility settings.
    func rebuild() async {
        guard let inputs else { return }
        let scope = scope
        let report = await core.compatibilityReport(
            scope: scope, library: inputs.library, playsets: inputs.playsets,
            treatingOptionalAsRequired: TreatOptionalAsRequiredSetting.isOn
        )
        // A rebuild for a scope the player has since left is dropped: the newer one sets it.
        guard scope == self.scope, report != self.report else { return }
        self.report = report
    }

    /// Imports Wine Skyve's compatibility catalogue again, replacing the snapshot.
    func reimport() async {
        catalogues = core.wineSkyveCatalogues()
        importSnapshot()
        await rebuild()
    }

    /// Fetches Steam's public details of the installed Workshop items, for the Steam rules.
    func refreshSteam() async {
        guard let library = inputs?.library else { return }
        isRefreshingSteam = true
        defer { isRefreshingSteam = false }
        do {
            try await core.refreshSteamDetails(for: library, using: AppSetup.current.steamClient)
            problem = nil
        } catch {
            log.error("Steam refresh failed: \(error)")
            problem = "Steam's item details couldn't be fetched: \(error.localizedDescription)"
        }
        await rebuild()
    }

    /// Runs the actions of these report items: one edit of the **Current playset**, then the
    /// **Subscription queue**, then, with ForceDownloadAndDeleteAsSoonAsRequested on, the folders
    /// of the items it unsubscribes from to the Trash, then the downloads of the items it
    /// subscribes to. The report
    /// rebuilds when the core sees the files change.
    func perform(_ ids: [CompatibilityItem.ID]) async {
        guard !ids.isEmpty else { return }
        let scope = scope
        await write { () async throws(CompatibilityActionFailure) in try await core.performCompatibilityActions(ids, scope: scope, treatingOptionalAsRequired: TreatOptionalAsRequiredSetting.isOn) }
    }

    /// Makes a bulk change to the packages of these report items, written as ``perform(_:)``
    /// writes.
    func perform(_ action: CompatibilityBulkAction, on ids: [CompatibilityItem.ID]) async {
        guard !ids.isEmpty else { return }
        let scope = scope
        await write { () async throws(CompatibilityActionFailure) in try await core.performCompatibilityBulkAction(action, on: ids, scope: scope, treatingOptionalAsRequired: TreatOptionalAsRequiredSetting.isOn) }
    }

    private func write(_ body: () async throws(CompatibilityActionFailure) -> CompatibilityActionOutcome) async {
        isPerforming = true
        defer { isPerforming = false }
        do {
            let outcome = try await body()
            if case .failure(let failure)? = outcome.apply {
                actionProblem = "The current playset was saved, but couldn't be applied: \(failure.message)"
            } else if outcome.isHeldByOtherPendingApply {
                actionProblem = "The current playset was saved, but not applied: another playset's pending apply waits."
            } else {
                actionProblem = nil
            }
            if !outcome.unsubscribed.isEmpty, PackageCleanupSetting.ForceDownloadAndDelete.isOn {
                await moveToTrash(unsubscribing: outcome.unsubscribed)
            }
            if !outcome.downloads.isEmpty {
                try await WorkshopSteamCommand.run(outcome.downloads)
            }
        } catch let failure as CompatibilityActionFailure {
            log.error("Report action failed: \(failure.message, privacy: .public)")
            actionProblem = failure.message
        } catch {
            log.error("Steam download command failed: \(error)")
            actionProblem = "Queued, but Steam's download couldn't be started: \(error.localizedDescription)"
        }
        // A queue-only action changes no file the library or playsets come from, so the report
        // is rebuilt here to show it queued.
        await rebuild()
    }

    /// Skyve's ForceDownloadAndDeleteAsSoonAsRequested, as in the Workshop section: the folders
    /// of the items just queued to unsubscribe from move to the Trash at once. A problem here
    /// doesn't replace one the apply already reported.
    private func moveToTrash(unsubscribing ids: [WorkshopID]) async {
        let problem: String?
        do {
            let outcome = try await core.moveUnsubscribingToTrash(ids, trash: AppSetup.current.trash)
            problem = outcome.failed.first.map { "Queued to unsubscribe, but \($0.item.lastPathComponent) stays: \($0.reason)" }
        } catch {
            log.error("Moving unsubscribed folders failed: \(error.message, privacy: .public)")
            problem = "Queued to unsubscribe, but the folders stay: \(error.message)"
        }
        if let problem, actionProblem == nil { actionProblem = problem }
    }

    /// Snoozes or unsnoozes report items, then rebuilds the report.
    func setSnoozed(_ snoozed: Bool, for items: [CompatibilityItem]) async {
        do {
            try core.setSnoozed(snoozed, for: items)
            actionProblem = nil
        } catch {
            log.error("Snooze failed: \(error.message, privacy: .public)")
            actionProblem = error.message
        }
        await rebuild()
    }

    /// Clears every snooze, then rebuilds the report.
    func resetSnoozes() async {
        do {
            try core.resetSnoozes()
            actionProblem = nil
        } catch {
            log.error("Snooze reset failed: \(error.message, privacy: .public)")
            actionProblem = error.message
        }
        await rebuild()
    }

    /// Reads another player's report from a `CompatibilityReport.json` or a Skyve log zip.
    /// Nothing is written, so it works in Read-only mode too.
    func importOtherReport(from file: URL) {
        do {
            otherReport = try core.importedCompatibilityReport(from: file)
            otherReportProblem = nil
        } catch {
            log.error("Report import failed: \(error.description, privacy: .public)")
            otherReportProblem = error.description
        }
    }

    /// Goes back to the player's own report.
    func closeOtherReport() {
        otherReport = nil
        otherReportProblem = nil
    }

    func items(for package: Package.ID) -> [CompatibilityItem] {
        report?.items(for: package) ?? []
    }

    func severity(for package: Package.ID) -> CompatibilitySeverity? {
        report?.severity(for: package)
    }

    private func refreshListing() {
        let listing = report?.listing(filter)
        if listing != self.listing { self.listing = listing }
    }

    private func importSnapshot() {
        do {
            try core.importCompatibilitySnapshot()
            problem = nil
        } catch {
            log.error("Snapshot import failed: \(error)")
            problem = String(describing: error)
        }
        snapshot = core.compatibilitySnapshot()
    }
}
