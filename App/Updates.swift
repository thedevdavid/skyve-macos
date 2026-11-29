import Foundation
import Observation
import Sparkle
import SwiftUI

/// The app's Sparkle updater. It starts only in a Release build whose `Info.plist` names both a
/// feed (`SUFeedURL`) and the public EdDSA key (`SUPublicEDKey`), which `Config/App.xcconfig`
/// sets. Debug builds, screenshot runs and unconfigured builds never reach the network, and
/// their "Check for Updates…" item stays disabled.
@Observable
final class AppUpdater {
    private(set) var canCheckForUpdates = false

    private let controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observation: NSKeyValueObservation?

    init() {
        guard Self.isConfigured else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = controller
        // Sparkle changes `canCheckForUpdates` on the main thread.
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) {
            [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    private static var isConfigured: Bool {
        #if DEBUG
        return false
        #else
        let keys = ["SUFeedURL", "SUPublicEDKey"]
        return keys.allSatisfy { key in
            let value = Bundle.main.object(forInfoDictionaryKey: key) as? String
            return !(value ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
        #endif
    }
}

/// "Check for Updates…" in the app menu, below "About".
struct UpdateCommands: Commands {
    let updater: AppUpdater

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton(updater: updater)
        }
    }
}

/// A `View`, so its body tracks `canCheckForUpdates` as the updater changes it.
private struct CheckForUpdatesButton: View {
    let updater: AppUpdater

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}
