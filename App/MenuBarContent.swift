import SkyveCore
import SwiftUI

/// The menu bar item's icon.
struct MenuBarLabel: View {
    var body: some View {
        Image(systemName: "building.2")
            .accessibilityLabel("skyve-macos")
    }
}

/// The menu bar item's menu: the **Current playset**, the core's **Pending apply** (or that
/// there is none), a request to **Make current** from a link or option that is held in
/// **Read-only mode**, whether the game or Skyve.exe is running, the **Cupertino report**'s
/// summary when there is one, and the launch and window commands. It changes only when the
/// model or router does.
struct MenuBarContent: View {
    let model: AppModel
    let router: AppRouter

    var body: some View {
        Text("Playset: \(model.playsets?.currentPlaysetName ?? "None")")
        Text(model.pendingApply.summary)
        if let heldSwitch {
            Text(heldSwitch)
        }
        Text(running)
        if let cupertino = CupertinoModel.shared(for: model.core).cupertino, cupertino.report != .notFound {
            Text(cupertino.summary)
        }
        Divider()
        Button("Launch Game") { router.requestLaunch() }
            .disabled(model.coexistence?.processes.isGameRunning ?? false)
        Button("Open Window") { router.openWindow() }
        Divider()
        Button("Quit skyve-macos") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// A request to **Make current** from a link or option is held until it is applied.
    private var heldSwitch: String? {
        guard let name = router.makeCurrentRequest, !Playsets.isSamePlayset(name, model.playsets?.currentPlaysetName) else { return nil }
        return "Held: make \(name) current (apply it, or launch from the app)"
    }

    private var running: String {
        guard let processes = model.coexistence?.processes else { return "Checking the game and Skyve.exe…" }
        switch (processes.isGameRunning, processes.isSkyveRunning) {
        case (true, true): return "Game and Skyve.exe running"
        case (true, false): return "Game running"
        case (false, true): return "Skyve.exe running"
        case (false, false): return "Game and Skyve.exe not running"
        }
    }
}
