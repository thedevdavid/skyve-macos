import AppKit
import OSLog
import SkyveCore
import SwiftUI

/// Where the window is, and what was asked of the app from a link, a command-line option, the
/// menu bar or a menu command. It lives as long as the app, so requests that arrive with the
/// window closed open it.
@Observable
final class AppRouter {
    private let core: Core

    /// The sidebar section the window shows.
    var section: SidebarSection? = .dashboard
    /// The playset chosen in the Playsets section, or `nil` for the **Current playset**.
    var chosenPlaysetName: String?
    /// Whether the Mods section shows the **Load order** instead of the table.
    var showsLoadOrder = false
    /// The tab the Playsets section shows for the chosen playset.
    var playsetTab = PlaysetTab.contents
    /// The last menu bar command for the section shown, which that section carries out.
    private(set) var commandRequest: SectionCommandRequest?
    /// The playset a link or option asked to make current (**Make current**). It is held, with
    /// its **Apply preview** shown, so a link never writes on its own: the player applies it
    /// there, and a launch from the app applies it first. Not kept across launches.
    private(set) var makeCurrentRequest: String?
    /// The alerts waiting to be shown, oldest first, so one request's alert never hides
    /// another's.
    private(set) var alerts: [RouterAlert] = []
    /// SwiftUI's action that opens the main window, handed over by the app's body at launch,
    /// with or without the window and the menu bar item.
    @ObservationIgnored private var openWindowAction: OpenWindowAction?
    /// A request asked for the window before the action was handed over.
    @ObservationIgnored private var opensWindowWhenAble = false
    /// A launch is being worked out, so another request is dropped.
    @ObservationIgnored private var isLaunching = false

    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "AppRouter")

    init(core: Core) {
        self.core = core
    }

    /// Runs a request. `atStart` is true for the options the app was started with, so Skyve's
    /// `-noWindow` quits once it is done.
    func handle(_ request: AppRequest, atStart: Bool = false) {
        log.notice("Request: \(String(describing: request), privacy: .public)")
        switch request {
        case .makeCurrent(let name):
            makeCurrentRequest = name
            playsetTab = .applyPreview
            showPlayset(named: name)
        case .unknownPlayset(let name):
            alerts.append(.unknownPlayset(name))
            openWindow()
        case .launch:
            requestLaunch()
        case .unknownLink(let link):
            alerts.append(.unknownLink(link))
            openWindow()
        case .skyveOptions(let options):
            Task {
                let done = await runSkyveOptions(applying: options.playset, launches: options.launches, withoutWindow: options.withoutWindow)
                if !options.withoutWindow || !done {
                    openWindow()
                } else if atStart, alerts.isEmpty {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }

    /// Skyve's `-profile` and `-launch`: the playset is applied unasked, as Skyve does, then
    /// the game is launched. An apply that is refused holds the request instead, with its
    /// **Apply preview** shown, and nothing is launched. Returns whether both ran: not when
    /// the apply waits as a **Pending apply**, which only a running app carries out, nor when
    /// another launch was being worked out.
    private func runSkyveOptions(applying playset: String?, launches: Bool, withoutWindow: Bool) async -> Bool {
        var done = true
        if let playset {
            do throws(ApplyFailure) {
                if case .pending = try await core.apply(playsetNamed: playset) { done = false }
                makeCurrentRequest = nil
            } catch {
                log.notice("-profile \(playset, privacy: .public) refused: \(error.message, privacy: .public)")
                handle(.makeCurrent(playset))
                return false
            }
        }
        if launches {
            guard let launch = requestLaunch(asking: !withoutWindow) else { return false }
            await launch.value
        }
        return done
    }

    /// Shows a playset in the Playsets section. It only navigates: the **Current playset**
    /// stays as it is.
    func showPlayset(named name: String) {
        chosenPlaysetName = name
        show(.playsets)
    }

    /// Shows a sidebar section, opening the window if it is closed.
    func show(_ section: SidebarSection) {
        self.section = section
        openWindow()
    }

    /// Hands a menu bar command to the section shown. Each request is new, so the same command
    /// chosen twice runs twice.
    func request(_ command: SectionCommand) {
        commandRequest = SectionCommandRequest(command: command)
    }

    /// Removes the alert on screen, the oldest, once the player has answered it.
    func dismissAlert() {
        if !alerts.isEmpty { alerts.removeFirst() }
    }

    /// Opens the main window, or brings it forward, and makes the app the active one.
    func openWindow() {
        guard let openWindowAction else {
            opensWindowWhenAble = true
            return
        }
        openWindowAction(id: Self.mainWindowID)
        NSApplication.shared.activate()
    }

    /// The main window's scene id.
    static let mainWindowID = "main"

    /// Takes SwiftUI's `openWindow` action, and opens the window if a request already asked.
    func takeOpenWindowAction(_ action: OpenWindowAction) {
        openWindowAction = action
        guard opensWindowWhenAble else { return }
        opensWindowWhenAble = false
        // After the scene update that handed the action over.
        Task { openWindow() }
    }

    /// Launches the game at once, as Skyve does, from the toolbar, the Game menu, the menu bar,
    /// a link, `--launch` or Skyve's `-launch`. It asks only when a link or option holds a
    /// **Make current** request, because launching would then apply that playset, and a link
    /// never writes on its own. A blocked launch says why. A request that arrives while one is
    /// being worked out is dropped, so a double click runs Steam once: it then returns `nil`,
    /// and otherwise the launch's task. Without `asking`, as with Skyve's `-noWindow`, Skyve's
    /// FPS Booster question isn't asked.
    @discardableResult
    func requestLaunch(asking: Bool = true) -> Task<Void, Never>? {
        launchingOnce { [self] in
            let plan = await core.launchPlan(steamApp: Core.installedSteamApp(), refreshWorkshopPlaysets: RefreshWorkshopSetting.playsets)
            log.notice("Launch plan: \(String(describing: plan), privacy: .public)")
            if case .ready(let command) = plan, makeCurrentRequest == nil {
                await launch(command, askingAboutFPSBooster: asking)
            } else {
                showLaunchPlan(plan)
            }
        }
    }

    /// Runs one launch's work at a time: while one is being worked out, another is dropped and
    /// `nil` returned, so a double click, or an answer to a launch question given twice, runs
    /// Steam once.
    @discardableResult
    private func launchingOnce(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard !isLaunching else { return nil }
        isLaunching = true
        return Task {
            defer { isLaunching = false }
            await work()
        }
    }

    /// Asks the running game to quit, as Skyve's launch button does while the game runs.
    func stopGame() {
        core.stopGame()
    }

    /// Drops a held **Make current** request, once the player applied a playset themselves.
    func clearMakeCurrentRequest() {
        makeCurrentRequest = nil
    }

    /// The playset a **Pending apply** waits to apply, if one is recorded.
    var pendingApplyName: String? {
        core.pendingApply()?.playsetName
    }

    /// Runs the player's confirmed launch of a held **Make current** request.
    func confirmLaunch(_ command: LaunchCommand) {
        launchingOnce { [self] in await launch(command) }
    }

    /// The player's answer to excluding FPS Booster before a Debug Mono launch, as Skyve asks
    /// it. Yes excludes it from the launch's playset, which applies it, and works the launch
    /// out again; No is remembered, so the question isn't asked again. Either way the game
    /// then starts.
    func answerFPSBooster(_ command: LaunchCommand, exclude: Bool) {
        launchingOnce { [self] in
            guard exclude, let id = command.fpsBooster, let playset = command.playsetName else {
                FPSBoosterPromptSetting.isOn = true
                await launch(command, askingAboutFPSBooster: false)
                return
            }
            do throws(PlaysetEditFailure) {
                _ = try await core.editPlayset(named: playset, [.setModIncluded(id, false)])
            } catch {
                alerts.append(.launchFailed("FPS Booster couldn't be excluded: \(error.message)"))
                openWindow()
                return
            }
            let replanned = await core.launchPlan(steamApp: Core.installedSteamApp(), refreshWorkshopPlaysets: RefreshWorkshopSetting.playsets)
            guard case .ready(let ready) = replanned else {
                showLaunchPlan(replanned)
                return
            }
            await launch(ready, askingAboutFPSBooster: false)
        }
    }

    /// Runs a launch command. A held **Make current** request is applied first, and the launch
    /// is then worked out again, so the game starts with that playset's options. While
    /// Skyve.exe runs, or when that apply is refused, such as in **Read-only mode**, the request
    /// stays held and the game starts as planned: an apply then could only wait until after the
    /// game session.
    private func launch(_ command: LaunchCommand, askingAboutFPSBooster: Bool = true) async {
        var command = command
        if let held = makeCurrentRequest, !(await core.coexistence().processes.isSkyveRunning) {
            do throws(ApplyFailure) {
                if case .applied = try await core.apply(playsetNamed: held) {
                    makeCurrentRequest = nil
                    let replanned = await core.launchPlan(steamApp: Core.installedSteamApp(), refreshWorkshopPlaysets: RefreshWorkshopSetting.playsets)
                    guard case .ready(let ready) = replanned else {
                        showLaunchPlan(replanned)
                        return
                    }
                    command = ready
                }
            } catch {
                log.notice("Make current \(held, privacy: .public) refused before launch: \(error.message, privacy: .public)")
                if case .noSuchPlayset = error { makeCurrentRequest = nil }
            }
        }
        if askingAboutFPSBooster, command.fpsBooster != nil, !FPSBoosterPromptSetting.isOn {
            alerts.append(.fpsBooster(command))
            openWindow()
            return
        }
        await IncludedEnabledSetting.matchEnabledToIncluded(core: core)
        do {
            try await core.launch(command)
            core.recordLaunch(command)
        } catch let blocker as LaunchBlocker {
            showLaunchPlan(.blocked(blocker))
        } catch {
            core.recordLaunchFailure(error.localizedDescription)
            alerts.append(.launchFailed(error.localizedDescription))
            openWindow()
        }
    }

    /// Shows a launch plan that didn't start the game; a blocked one also goes in the app's log.
    private func showLaunchPlan(_ plan: LaunchPlan) {
        if case .blocked(let blocker) = plan { core.recordLaunchFailure(String(describing: blocker)) }
        alerts.append(.launch(plan))
        openWindow()
    }
}

enum RouterAlert: Equatable {
    case launch(LaunchPlan)
    /// Debug Mono is on and FPS Booster is included: Skyve's question whether to exclude it.
    case fpsBooster(LaunchCommand)
    case unknownPlayset(String)
    case unknownLink(String)
    case launchFailed(String)
}
