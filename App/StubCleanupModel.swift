import Foundation
import Observation
import OSLog
import SkyveCore

/// Skyve's Cleanup button: a stub run of the game, after which the Workshop folders that the
/// **Companion mod**'s fresh `SubscriptionList.txt` leaves out move to the Trash, and the
/// subscribed items with no folder download again.
///
/// One model per run of the app, so leaving Utilities doesn't stop a cleanup that waits for its
/// list. It waits on the window's own updates (the **Skyve folder**'s changes and the game's
/// state), never on a timer.
@Observable
final class StubCleanupModel {
    enum State: Equatable {
        case idle
        /// The stub run started then, and the Companion mod's list or the game's quit is awaited.
        case waiting(since: Date)
        case finished(StubRunOutcome)
        /// Nothing was done, for this reason.
        case stopped(String)
    }

    let core: Core
    private(set) var state = State.idle

    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "StubCleanup")

    private init(core: Core) {
        self.core = core
    }

    private static var models: [Roots: StubCleanupModel] = [:]

    /// The one model for the core's roots, kept for the whole run.
    static func shared(for core: Core) -> StubCleanupModel {
        if let model = models[core.roots] { return model }
        let model = StubCleanupModel(core: core)
        models[core.roots] = model
        return model
    }

    var isWaiting: Bool {
        if case .waiting = state { true } else { false }
    }

    /// Starts the stub run, then follows `model` until the cleanup after it is done.
    func start(following model: AppModel) async {
        guard following == nil else { return }
        let command: LaunchCommand
        switch await core.stubRunPlan(steamApp: Core.installedSteamApp()) {
        case .ready(let ready): command = ready
        case .blocked(let blocker):
            state = .stopped(Self.reason(blocker))
            return
        }
        let startedAt = Date.now
        do {
            try await core.launch(command)
        } catch let blocker as LaunchBlocker {
            state = .stopped(Self.reason(blocker))
            return
        } catch {
            state = .stopped("The game couldn't be started: \(error.localizedDescription)")
            return
        }
        state = .waiting(since: startedAt)
        following = Task {
            await follow(model, startedAt: startedAt)
            // A cancelled follow was already let go, maybe for a newer one.
            if !Task.isCancelled { following = nil }
        }
    }

    /// Stops waiting. A stub run already started isn't stopped, and nothing is moved.
    func cancel() {
        following?.cancel()
        following = nil
        state = .idle
    }

    private func follow(_ model: AppModel, startedAt: Date) async {
        for await _ in Observations({ (model.previewRevision, model.coexistence?.processes.isGameRunning) }) {
            if Task.isCancelled { return }
            do throws(WriteFailure) {
                let result = try await core.cleanUpAfterStubRun(
                    startedAt: startedAt,
                    packageCleanup: !PackageCleanupSetting.DisablePackageCleanup.isOn,
                    trash: AppSetup.current.trash
                )
                switch result {
                case .waitingForList:
                    continue
                case .listWithoutCompanionMod:
                    state = .stopped("The Companion mod's list doesn't name the Companion mod itself, so nothing was moved or downloaded.")
                case .finished(let outcome):
                    state = .finished(outcome)
                    if !outcome.downloads.isEmpty {
                        await WorkshopUpdatesModel.shared(for: core).run(outcome.downloads)
                    }
                }
                return
            } catch {
                // The moves wait for the stub run's game to quit.
                if error == .gameRunning { continue }
                log.error("Cleanup after the stub run failed: \(error.message, privacy: .public)")
                state = .stopped(error.message)
                return
            }
        }
    }

    private static func reason(_ blocker: LaunchBlocker) -> String {
        switch blocker {
        case .gameRunning: "Close the game first: the cleanup starts it on its own."
        case .steamMissing: "Steam isn't installed."
        default: "The game couldn't be started."
        }
    }
}
