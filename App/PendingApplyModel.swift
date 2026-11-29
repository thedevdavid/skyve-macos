import Observation
import OSLog
import SkyveCore
import UserNotifications

/// The core's **Pending apply**, for the menu bar and the playset detail. It follows
/// ``Core/pendingApplyUpdates()``, which also runs a recorded apply once the game and
/// Skyve.exe have quit, and posts a notification when it does.
@Observable
final class PendingApplyModel {
    let core: Core

    /// The **Pending apply** recorded now, or `nil` when there is none.
    private(set) var pending: PendingApply?
    /// Why the recorded apply couldn't run, as the app shows it.
    private(set) var problem: String?

    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "PendingApply")

    init(core: Core) {
        self.core = core
    }

    /// Follows the pending apply until the calling task is cancelled.
    func run() async {
        for await update in core.pendingApplyUpdates() {
            switch update {
            case .status(let pending):
                self.pending = pending
                if pending == nil { problem = nil }
            case .applied(let pending, _):
                problem = nil
                await notifyApplied(pending)
            case .failed(let pending, let reason):
                log.error("Pending apply of \(pending.playsetName, privacy: .public) failed: \(reason, privacy: .public)")
                problem = reason
            }
        }
    }

    /// The pending apply as one line, including when there is none.
    var summary: String {
        guard let pending else { return "No pending apply" }
        return "Pending: apply \(pending.playsetName) once the game and Skyve.exe have quit"
    }

    private func notifyApplied(_ pending: PendingApply) async {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "Playset applied"
        content.body = "\(pending.playsetName) was applied now that the game and Skyve.exe have quit."
        try? await center.add(UNNotificationRequest(identifier: "pending-apply", content: content, trigger: nil))
    }
}
