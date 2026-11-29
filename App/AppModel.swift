import Observation
import OSLog
import SkyveCore

/// Everything the window shows, kept current from the core's change streams.
///
/// It reads once, then rereads an area only when ``Core/changes()`` reports a file in it.
/// Each value is replaced only when it differs, so a burst that changes nothing redraws
/// nothing. Nothing runs on a timer.
@Observable
final class AppModel {
    let core: Core

    private(set) var discovery: Discovery?
    private(set) var library: Library?
    private(set) var playsets: Playsets?
    private(set) var coexistence: Coexistence?
    /// Cupertino's report, for the menu bar's status line.
    private(set) var cupertino: Cupertino?
    /// Goes up each time a **Game-side file** or the **Skyve folder** changes, so an
    /// **Apply preview** on screen is computed again.
    private(set) var previewRevision = 0

    /// The **Compatibility report**, rebuilt with the library and playsets.
    let compatibility: CompatibilityModel
    /// The **Pending apply**, which runs once the game and Skyve.exe have quit.
    let pendingApply: PendingApplyModel

    /// Whether a ``reloadAll()`` the player asked for hasn't finished yet.
    private(set) var isReloadingAll = false

    @ObservationIgnored private var pending: Set<Change> = []
    @ObservationIgnored private var requestReload: AsyncStream<Void>.Continuation?
    @ObservationIgnored private let log = Logger(subsystem: "skyve-macos", category: "AppModel")

    init(core: Core) {
        self.core = core
        compatibility = CompatibilityModel(core: core)
        pendingApply = PendingApplyModel(core: core)
    }

    /// Reads everything, then follows the core's changes and coexistence updates until the
    /// calling task is cancelled.
    func run() async {
        // Subscribe before the first read, so nothing that changes during it is missed.
        let changes = core.changes()
        let coexistenceUpdates = core.coexistenceUpdates()
        // One reload runs at a time; bursts that arrive meanwhile are merged into the next one.
        let (reloadNeeded, requestReload) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        self.requestReload = requestReload
        pending = [.rescanAll]
        requestReload.yield()

        await withDiscardingTaskGroup { group in
            group.addTask {
                for await burst in changes {
                    await self.enqueue(burst)
                    requestReload.yield()
                }
                requestReload.finish()
            }
            group.addTask {
                for await _ in reloadNeeded {
                    await self.reloadPending()
                }
            }
            group.addTask {
                await self.pendingApply.run()
            }
            group.addTask {
                for await state in coexistenceUpdates {
                    await self.setCoexistence(state)
                }
            }
        }
    }

    private func setCoexistence(_ state: Coexistence) {
        let gameQuit = coexistence?.processes.isGameRunning == true && !state.processes.isGameRunning
        update(\.coexistence, to: state)
        if gameQuit {
            Task { await OverrideGameChangesSetting.afterGameSession(core: core) }
        }
    }

    /// Reads everything again, as at launch, for Utilities' Reload All Data. It runs as the
    /// next reload, so it never overlaps one that the file changes started.
    func reloadAll() {
        guard let requestReload else { return }
        isReloadingAll = true
        pending.insert(.rescanAll)
        requestReload.yield()
    }

    private func enqueue(_ burst: Set<Change>) {
        pending.formUnion(burst)
    }

    private func reloadPending() async {
        let scope = ReloadScope(pending)
        let reloadsAll = pending.contains(.rescanAll)
        pending = []
        defer { if reloadsAll { isReloadingAll = false } }
        if scope.isEmpty { return }

        async let discovery = scope.discovery ? core.discovery() : nil
        async let library = scope.library ? timedLibrary() : nil
        async let playsets = scope.playsets ? core.playsets() : nil
        async let cupertino = scope.cupertino ? core.cupertino() : nil

        if let discovery = await discovery { update(\.discovery, to: discovery) }
        if let cupertino = await cupertino { update(\.cupertino, to: cupertino) }
        // Both are set in one step, so the sections that follow them rebuild once.
        let newLibrary = await library
        let newPlaysets = await playsets
        if let newLibrary { update(\.library, to: newLibrary) }
        if let newPlaysets { update(\.playsets, to: newPlaysets) }
        if scope.preview { previewRevision += 1 }
        if scope.preview, let library = self.library, let playsets = self.playsets {
            await compatibility.update(library: library, playsets: playsets)
        }
    }

    private func timedLibrary() async -> Library {
        let start = ContinuousClock.now
        let library = await core.library()
        log.info("Library scan: \(library.packages.count) packages in \(ContinuousClock.now - start, privacy: .public)")
        return library
    }

    /// Replaces a value only when it differs, so observers redraw only on a real change.
    @discardableResult
    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppModel, Value?>, to value: Value) -> Bool {
        guard self[keyPath: keyPath] != value else { return false }
        self[keyPath: keyPath] = value
        return true
    }
}

/// Which areas a set of changes makes the app read again.
private struct ReloadScope {
    var discovery = false
    var library = false
    var playsets = false
    var preview = false
    var cupertino = false

    init(_ changes: Set<Change>) {
        for change in changes {
            switch change {
            case .rescanAll:
                cupertino = true
                discovery = true
                library = true
                playsets = true
                preview = true
            case .skyveFile:
                // Playsets, `CurrentPlayset` and the Skyve-side **Game-side files**. Rereading
                // the playsets is cheap, and an unchanged result redraws nothing.
                playsets = true
                preview = true
            case .gameState:
                preview = true
            case .workshopPackage, .workshopRecord, .localMod, .localAsset:
                // The **Companion mod**'s presence is part of discovery, and a playset entry
                // is matched to the installed packages as the playsets are read.
                discovery = true
                library = true
                playsets = true
                preview = true
            case .cupertino:
                // The Cupertino section follows its own changes; this copy feeds the menu bar.
                cupertino = true
            }
        }
    }

    var isEmpty: Bool { !(discovery || library || playsets || preview || cupertino) }
}
