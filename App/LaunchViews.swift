import SkyveCore
import SwiftUI

/// The Game menu, with "Launch Game" and "Stop Game".
struct LaunchCommands: Commands {
    let router: AppRouter

    var body: some Commands {
        CommandMenu("Game") {
            Button("Launch Game") { router.requestLaunch() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Stop Game") { router.stopGame() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
        }
    }
}

/// The toolbar's game button: it launches the game, and stops it while it runs, as Skyve's
/// launch button does.
struct LaunchButton: View {
    let isGameRunning: Bool
    @Environment(AppRouter.self) private var router

    var body: some View {
        if isGameRunning {
            Button("Stop Game", systemImage: "stop.fill") { router.stopGame() }
                .help("Ask the game to quit")
        } else {
            Button("Launch Game", systemImage: "play.fill") { router.requestLaunch() }
                .help("Launch the game with the Current playset")
        }
    }
}

extension View {
    /// Shows the router's alerts: the question before a launch that would apply a held
    /// **Make current** request, why a launch can't run, and links the app can't follow.
    func routerAlerts() -> some View {
        modifier(RouterAlerts())
    }
}

private struct RouterAlerts: ViewModifier {
    @Environment(AppRouter.self) private var router
    @Environment(\.shownPath) private var shownPath

    func body(content: Content) -> some View {
        let alert = router.alerts.first
        content.alert(title(alert), isPresented: isPresented) {
            if case .launch(.ready(let command)) = alert {
                Button("Launch") { router.confirmLaunch(command) }
                Button("Cancel", role: .cancel) {}
            } else if case .fpsBooster(let command) = alert {
                Button("Exclude and Launch") { router.answerFPSBooster(command, exclude: true) }
                Button("Keep It and Launch") { router.answerFPSBooster(command, exclude: false) }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(message(alert))
        }
    }

    private var isPresented: Binding<Bool> {
        Binding { !router.alerts.isEmpty } set: { if !$0 { router.dismissAlert() } }
    }

    private func title(_ alert: RouterAlert?) -> String {
        switch alert {
        case .launch(.ready)?: "Apply \(router.makeCurrentRequest ?? "the playset") and launch?"
        case .fpsBooster?: "Exclude FPS Booster?"
        case .launch(.blocked)?, .launchFailed?: "Can't launch the game"
        case .unknownPlayset(let name)?: "No playset named “\(name)”"
        case .unknownLink?: "Link not recognised"
        case nil: ""
        }
    }

    private func message(_ alert: RouterAlert?) -> String {
        switch alert {
        case .launch(.ready(let command))?: LaunchDescription(command: command, makeCurrentRequest: router.makeCurrentRequest, pendingApplyName: router.pendingApplyName).text
        case .fpsBooster(let command)?: "Debug Mono is on, and FPS Booster gets in the way of a debugger, so Skyve offers to exclude it. Excluding it removes it from \(command.playsetName ?? "the playset"). If you keep it, this isn't asked again."
        case .launch(.blocked(let blocker))?: LaunchDescription.reason(blocker, shownPath: shownPath)
        case .launchFailed(let message)?: message
        case .unknownPlayset?: "A link or command-line option asked for a playset that isn't in the Skyve folder."
        case .unknownLink(let link)?: "skyve-macos doesn't know the link \(link.count > 200 ? String(link.prefix(200)) + "…" : link), so it did nothing. It opens skyve-macos://launch and skyve-macos://playset/<name>."
        case nil: ""
        }
    }
}

/// What a launch will do, in the player's words.
private struct LaunchDescription {
    let command: LaunchCommand
    let makeCurrentRequest: String?
    let pendingApplyName: String?

    var text: String {
        var lines: [String] = []
        if let name = command.playsetName {
            lines.append("Launches with the playset \(name).")
        } else {
            lines.append("Launches with no current playset, so with no launch options.")
        }
        if let makeCurrentRequest, !Playsets.isSamePlayset(makeCurrentRequest, command.playsetName) {
            lines.append("Applies \(makeCurrentRequest) first, which a link or option asked to make current, unless writes are refused or Skyve.exe is running.")
        }
        if let pendingApplyName {
            lines.append("The pending apply of \(pendingApplyName) hasn't run yet: it waits until Skyve.exe has quit and writes are allowed, so the game starts without it.")
        }
        lines.append("Runs: \(([command.executable.lastPathComponent] + command.arguments).joined(separator: " "))")
        return lines.joined(separator: "\n\n")
    }

    static func reason(_ blocker: LaunchBlocker, shownPath: ShownPath) -> String {
        switch blocker {
        case .gameRunning: "The game is already running."
        case .steamMissing(let url): "Steam isn't installed: there is no \(shownPath(url))."
        case .gameLoaderMissing(let url): "The playset launches the game directly, and there is no \(shownPath(url))."
        case .currentPlaysetMissing(let name): "The current playset, \(name), has no playset file, so its launch options are unknown."
        case .currentPlaysetUnreadable(let name): "The playset \(name) can't be read, so its launch options are unknown."
        case .developmentPlayer(let failure): failure.message
        }
    }
}
