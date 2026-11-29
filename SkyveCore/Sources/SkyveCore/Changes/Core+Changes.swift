import Synchronization

/// One thing that changed on disk, as the rest of the core rescans it.
public enum Change: Sendable, Hashable {
    /// A file in the **Skyve folder**, by its path relative to that folder, such as
    /// `Profiles/Default.json` or `CurrentPlayset`.
    case skyveFile(String)
    /// `userGameState.cgs`, which holds the **Enabled** flags.
    case gameState
    /// The Workshop **Package** with this **Workshop id**.
    case workshopPackage(WorkshopID)
    /// Steam's Workshop record, `appworkshop_255710.acf`, which says what is **Out of date**.
    case workshopRecord
    /// A local mod **Package**, by its folder name in `Addons/Mods`.
    case localMod(String)
    /// A local asset **Package**, by its file or folder name in `Addons/Assets`.
    case localAsset(String)
    /// **Cupertino**'s report, `Cupertino/report.json` in the **Game data folder**, or
    /// Cupertino's local mod folder.
    case cupertino
    /// The system dropped events or a watched folder moved, so everything must be rescanned.
    case rescanAll
}

extension Core {
    /// Yields the changes in the watched places: the **Skyve folder**, `userGameState.cgs`, the
    /// **Workshop folder**, the local mods and assets folders, Steam's Workshop record and the
    /// **Cupertino report**. A change in Cupertino's local mod folder is reported both as that
    /// local mod and as ``Change/cupertino``.
    ///
    /// Changes are coalesced: everything that happens while the consumer is busy, or before it
    /// asks for the next batch, arrives as one set, however FSEvents split it. It is driven by
    /// FSEvents; nothing runs while idle. Watching starts when this is called and stops when the
    /// stream is cancelled or released. The stream finishes at once if FSEvents can't watch the
    /// roots.
    public func changes() -> AsyncStream<Set<Change>> {
        let places = WatchedPlaces(roots: roots)
        return changes(watching: places.watchedPaths, in: places)
    }

    /// The changes in the **Skyve folder** alone, watching nothing else.
    func skyveFolderChanges() -> AsyncStream<Set<Change>> {
        let places = WatchedPlaces(roots: roots)
        return changes(watching: [places.skyveFolderPath], in: places)
    }

    private func changes(watching paths: [String], in places: WatchedPlaces) -> AsyncStream<Set<Change>> {
        guard let pending = PendingChanges(watching: paths, in: places) else {
            return AsyncStream { $0.finish() }
        }
        return AsyncStream(unfolding: { await pending.next() }, onCancel: { pending.stop() })
    }
}

/// The changes not yet handed to the consumer, merged into one set.
///
/// FSEvents adds to the set as events arrive; the consumer takes the whole set at once. A
/// signal with a buffer of one wakes the consumer, so any number of deliveries between two
/// takes become one batch.
private final class PendingChanges: Sendable {
    private let changes = SharedChanges()
    private let signal: AsyncStream<Void>
    private let signalContinuation: AsyncStream<Void>.Continuation
    private let watcher = Mutex<FileEventWatcher?>(nil)

    init?(watching paths: [String], in places: WatchedPlaces) {
        (signal, signalContinuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let watcher = FileEventWatcher(paths: paths) { [changes, signalContinuation] events in
            let new = places.changes(for: events)
            guard !new.isEmpty else { return }
            changes.set.withLock { $0.formUnion(new) }
            signalContinuation.yield()
        }
        guard let watcher else { return nil }
        self.watcher.withLock { $0 = watcher }
    }

    deinit { stop() }

    /// Waits until something has changed, then takes everything that has.
    func next() async -> Set<Change>? {
        for await _ in signal {
            let taken = changes.set.withLock { pending in
                defer { pending = [] }
                return pending
            }
            if !taken.isEmpty { return taken }
        }
        return nil
    }

    func stop() {
        watcher.withLock { watcher in
            watcher?.stop()
            watcher = nil
        }
        signalContinuation.finish()
    }
}

/// The pending set, in a class so the FSEvents handler can share it.
private final class SharedChanges: Sendable {
    let set = Mutex<Set<Change>>([])
}
