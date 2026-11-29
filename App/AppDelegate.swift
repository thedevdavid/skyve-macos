import AppKit
import SkyveCore

/// Owns the app's one model, router, notification centre, library tables and updater, so they
/// outlive the window, and takes the `skyve-macos://` links and command-line options, including
/// the ones a second copy of the app forwards. A copy that forwards quits in `init`, before it
/// opens the core or starts Sparkle.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    let router: AppRouter
    let notifications = NotificationCentre()
    let libraryTables = LibraryTables()
    let updater: AppUpdater
    /// Options forwarded by another copy before this one's start-up edit of the **Current
    /// playset** is done, held so a `-profile` apply never runs in the middle of it; `nil`
    /// once they run as they arrive.
    private var heldForwardedArguments: [[String]]? = []

    override init() {
        if RunningInstance.forward(AppDelegate.arguments) { exit(0) }
        let setup = AppSetup.current
        let core = Core.open(roots: setup.roots, processProbe: setup.processProbe, writePolicy: ReadOnlyModeSetting.launchPolicy)
        model = AppModel(core: core)
        router = AppRouter(core: core)
        updater = AppUpdater()
        super.init()
        // Listening from the start, so a copy started while this one is still starting
        // reaches it.
        RunningInstance.receiveForwardedArguments { [weak self] arguments in
            guard let self else { return }
            if heldForwardedArguments != nil {
                heldForwardedArguments?.append(arguments)
            } else {
                handleForwarded(arguments)
            }
        }
    }

    /// Runs what another copy forwarded. A copy started with no options asks for the window.
    private func handleForwarded(_ arguments: [String]) {
        guard !arguments.isEmpty else {
            router.openWindow()
            return
        }
        for request in model.core.requests(fromArguments: arguments) {
            router.handle(request)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let save = LogBundleSaveRun.requested {
            Task { await save.run(core: model.core) }
            return
        }
        #endif
        IncludedEnabledSetting.settle(core: model.core)
        Task { await model.run() }
        Task { await notifications.run(model: model) }
        Task { await libraryTables.run(following: model) }
        Task { await TroubleshootingFollower.run(core: model.core, router: router) }
        #if DEBUG
        if let screenshots = ScreenshotRun.requested {
            Task { await screenshots.run(model: model, router: router) }
            return
        }
        // After the screenshot run, so its PNGs never show these lines in the app's log.
        WindowFrameLog.start(core: model.core)
        #endif
        Task {
            // The options run after the start's own edit of the Current playset, so Skyve's
            // `-profile` apply comes last.
            await IncludedEnabledSetting.excludeDisabledModsAtStart(core: model.core)
            for request in model.core.requests(fromArguments: Self.arguments) {
                router.handle(request, atStart: true)
            }
            let held = heldForwardedArguments ?? []
            heldForwardedArguments = nil
            held.forEach(handleForwarded)
        }
    }

    /// The command-line options the app was started with.
    static let arguments = Array(CommandLine.arguments.dropFirst())

    func application(_ application: NSApplication, open urls: [URL]) {
        for request in urls.compactMap(model.core.request(from:)) {
            router.handle(request)
        }
    }

    /// The menu bar item keeps the app useful with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
