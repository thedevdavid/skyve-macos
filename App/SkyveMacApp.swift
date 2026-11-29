import SkyveCore
import SwiftUI

@main
struct SkyveMacApp: App {
    /// Owns the one model, so only one set of file watchers runs, with or without the window,
    /// and the updater, so a copy that forwards its options and quits never starts Sparkle.
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage(ShownDate.key) private var showsDatesRelatively = true
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        // The router opens the window with the app's own action, taken here because the app's
        // body runs at launch whatever shows: no view, not even the menu bar item's, has to
        // exist for a link or option to open the window.
        // swiftlint:disable:next redundant_discardable_let - a statement in a result builder
        let _ = delegate.router.takeOpenWindowAction(openWindow)
        Window("skyve-macos", id: AppRouter.mainWindowID) {
            MainWindow(model: delegate.model)
                .environment(delegate.router)
                .environment(delegate.notifications)
                .environment(delegate.libraryTables)
                .environment(\.shownPath, ShownPath(roots: delegate.model.core.roots))
                .environment(\.shownDate, ShownDate(isRelative: showsDatesRelatively))
                .frame(minWidth: 1000, minHeight: 640)
        }
        // Most of the screen the first time, centred; after that the size the player left it at.
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect.size
            return WindowPlacement(size: CGSize(width: max(1200, screen.width * 0.85), height: max(760, screen.height * 0.85)))
        }
        .defaultLaunchBehavior(keepsWindowClosed ? .suppressed : .automatic)
        // Skyve's `-noWindow` keeps the window closed, so macOS mustn't reopen it either.
        .restorationBehavior(keepsWindowClosed ? .disabled : .automatic)
        .commands {
            UpdateCommands(updater: delegate.updater)
            SidebarCommands()
            ToolbarCommands()
            InspectorCommands()
            LaunchCommands(router: delegate.router)
            SectionCommands(router: delegate.router)
            WhatsNewCommands()
            HelpCommands()
        }

        Window("What's New", id: WhatsNewSetting.windowID) {
            WhatsNewView()
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentSize)

        Settings {
            SettingsView(core: delegate.model.core)
                .environment(\.shownPath, ShownPath(roots: delegate.model.core.roots))
                .environment(\.shownDate, ShownDate(isRelative: showsDatesRelatively))
        }

        MenuBarExtra {
            MenuBarContent(model: delegate.model, router: delegate.router)
        } label: {
            MenuBarLabel()
        }
    }

    private var keepsWindowClosed: Bool {
        AppRequest.argumentsKeepWindowClosed(AppDelegate.arguments)
    }
}

/// The Help menu: Skyve's Discord server and guide, and this app's release notes, in place of
/// a help book the app doesn't have.
private struct HelpCommands: Commands {
    static let discord = URL(string: "https://discord.gg/E4k8ZEtRxd")
    static let guide = URL(string: "https://bit.ly/40x93vk")
    static let changelog = URL(string: "https://github.com/thedevdavid/skyve-macos/releases")

    var body: some Commands {
        CommandGroup(replacing: .help) {
            if let discord = Self.discord {
                Link("Skyve Discord", destination: discord)
            }
            if let guide = Self.guide {
                Link("Skyve Guide", destination: guide)
            }
            Divider()
            if let changelog = Self.changelog {
                Link("skyve-macos Changelog", destination: changelog)
            }
        }
    }
}
