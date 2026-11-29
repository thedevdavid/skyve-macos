#if DEBUG
import AppKit
import SkyveCore

/// Debug only: records the main window's size and position in the app's own log once it has
/// opened and once each resize settles, so a drag records one line.
enum WindowFrameLog {
    /// The main window's `id` in `SkyveMacApp`, which SwiftUI gives its `NSWindow` as its
    /// identifier.
    private static let windowID = "main"
    private static var pending: Task<Void, Never>?

    static func start(core: Core) {
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let window, isMain(window) else { return }
                    recordWhenSettled(window, core: core)
                }
            }
        }
        // At launch, whether or not the window's first layout resized it.
        Task {
            for _ in 0..<100 {
                if let window = NSApp.windows.first(where: isMain) {
                    recordWhenSettled(window, core: core)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private static func isMain(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue == windowID && window.isVisible
    }

    private static func recordWhenSettled(_ window: NSWindow, core: Core) {
        pending?.cancel()
        pending = Task { [weak window] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let window, !window.inLiveResize else { return }
            core.recordWindowFrame(window.frame)
        }
    }
}
#endif
