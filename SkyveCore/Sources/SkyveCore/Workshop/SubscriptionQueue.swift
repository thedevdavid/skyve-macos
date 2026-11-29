import Foundation

/// The **Subscription queue**: the Workshop ids the **Companion mod** subscribes to or
/// unsubscribes from the next time the game runs.
public struct SubscriptionQueue: Sendable, Equatable {
    /// Subscribes at next game start, in queue order.
    public var subscribing: [WorkshopID]
    /// Unsubscribes at next game start, in queue order.
    public var unsubscribing: [WorkshopID]
    /// The items the **Companion mod** last reported as subscribed, from
    /// `SubscriptionList.txt`, or `nil` when the file isn't there. Skyve deletes it once it has
    /// read it, so it is often missing.
    public var subscribedInGame: [WorkshopID]?
    /// Why `SubscriptionTransfer.xml` exists but can't be read. Its queue then reads as empty,
    /// and a preview refuses to replace it.
    public var problem: String?
    /// Items this app queued to subscribe to that the **Companion mod** has processed, so they
    /// are subscribed in the game, but that have no Workshop folder yet: waiting for Steam's
    /// download. Read from the app's own record of the queues it wrote.
    public var processedSubscribing: [WorkshopID] = []
    /// Items this app queued to unsubscribe from that the **Companion mod** has processed, but
    /// whose Workshop folder is still there: waiting for Steam to remove it.
    public var processedUnsubscribing: [WorkshopID] = []

    /// Whether neither list of `SubscriptionTransfer.xml` holds an id. Items waiting for Steam
    /// don't count.
    public var isEmpty: Bool { subscribing.isEmpty && unsubscribing.isEmpty }

    static let transferFileName = "SubscriptionTransfer.xml"
    static let listFileName = "SubscriptionList.txt"

    init(skyveFolder: URL) {
        let transfer = SubscriptionTransferFile.read(in: skyveFolder)
        let file = (try? transfer?.get()) ?? SubscriptionTransferFile()
        self.init(file: file, subscribedInGame: Self.subscribedInGame(in: skyveFolder))
        if case .failure(let error) = transfer {
            problem = error.description
        }
    }

    init(file: SubscriptionTransferFile, subscribedInGame: [WorkshopID]?) {
        subscribing = (file.subscribeTo ?? []).map(WorkshopID.init(rawValue:))
        unsubscribing = (file.unsubscribingFrom ?? []).map(WorkshopID.init(rawValue:))
        self.subscribedInGame = subscribedInGame
    }

    static func subscribedInGame(in skyveFolder: URL) -> [WorkshopID]? {
        guard let data = try? Data(contentsOf: skyveFolder.appending(path: listFileName)) else { return nil }
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { WorkshopID($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// One change to the **Subscription queue**.
///
/// As in Skyve, asking again toggles: an id already in the list a change targets is taken back
/// out of it. Subscribe All, Unsubscribe All and the **Compatibility report**'s actions pass
/// `keepingQueued`, so an id they find queued stays queued.
public enum SubscriptionQueueChange: Sendable, Hashable {
    /// Each item subscribes at next game start, or is taken out of the subscribe list when it
    /// is queued to subscribe already. An id newly queued to subscribe is taken out of the
    /// unsubscribe list, which is this app's own rule.
    case subscribe([WorkshopID])
    /// Each item unsubscribes at next game start, or is taken out of the unsubscribe list when
    /// it is queued to unsubscribe already. An id newly queued to unsubscribe is taken out of
    /// the subscribe list, which is this app's own rule.
    case unsubscribe([WorkshopID])
}

/// What a queued item does at next game start.
public enum QueuedSubscriptionChange: Sendable, Hashable {
    case subscribes
    case unsubscribes
}

extension SubscriptionQueue {
    /// What the item is queued to do, or `nil` when it isn't queued.
    public func change(of id: WorkshopID) -> QueuedSubscriptionChange? {
        if subscribing.contains(id) { return .subscribes }
        if unsubscribing.contains(id) { return .unsubscribes }
        return nil
    }

    /// What the **Companion mod** did to the item from this app's queue while Steam hasn't
    /// finished it, or `nil` when nothing is waiting.
    public func processedChange(of id: WorkshopID) -> QueuedSubscriptionChange? {
        if processedSubscribing.contains(id) { return .subscribes }
        if processedUnsubscribing.contains(id) { return .unsubscribes }
        return nil
    }

    /// The queue with the items waiting for Steam that `record` gives.
    func resolving(_ record: WrittenQueue, isInstalled: (WorkshopID) -> Bool) -> SubscriptionQueue {
        guard problem == nil else { return self }
        var queue = self
        (queue.processedSubscribing, queue.processedUnsubscribing) = record.waiting(after: self, isInstalled: isInstalled)
        return queue
    }
}

/// What a queue change would do to `SubscriptionTransfer.xml`, computed in memory. The file
/// is always read, merged and written back, never overwritten.
public struct SubscriptionQueuePreview: Sendable, Equatable {
    /// The queue as it would read afterwards.
    public var queue: SubscriptionQueue
    public var write: SubscriptionQueueWrite
    /// Why the change would be refused now, or `nil` when it would be written.
    public var readOnlyReason: ReadOnlyReason?
}

/// What ``Core/changeSubscriptionQueue(_:keepingQueued:)`` did.
public struct SubscriptionQueueOutcome: Sendable, Equatable {
    /// The queue as it reads now.
    public var queue: SubscriptionQueue
    public var write: SubscriptionQueueWrite
    /// The Steam commands that start the downloads of the items just queued to subscribe.
    /// The core only builds them; the app runs them with ``WorkshopSteamCommand/run(_:)``.
    public var downloads: [WorkshopSteamCommand]
}

/// What a queue change does to `SubscriptionTransfer.xml`.
public enum SubscriptionQueueWrite: Sendable, Equatable {
    /// The merged queue reads the same, so the file is left as it is.
    case unchanged
    /// The file is written with these bytes, as Skyve's `XmlSerializer` writes it.
    case rewritten(Data)
    /// Both lists end up empty, so the file is deleted, as Skyve does.
    case deleted
    /// The change is refused and the file left as it is: it can't be read (Skyve would treat
    /// it as empty and write over it), or the change would unsubscribe from the
    /// **Companion mod**.
    case refused(reason: String)
}

/// Why ``Core/changeSubscriptionQueue(_:keepingQueued:)`` changed nothing.
public enum SubscriptionQueueFailure: Error, Sendable, Equatable {
    /// The **Write gate** refused, or the file couldn't be written.
    case write(WriteFailure)
    /// `SubscriptionTransfer.xml` can't be read, so it is never replaced.
    case unreadable(reason: String)
    /// There is no **Skyve folder** to keep the queue in. The app never creates it.
    case noSkyveFolder
    /// The change would unsubscribe from the **Companion mod**, which stays subscribed: it is
    /// what processes the queue and applies the **Game-side files**.
    case companionModStaysSubscribed

    public var message: String {
        switch self {
        case .write(let failure): failure.message
        case .unreadable(let reason): "SubscriptionTransfer.xml can't be read, so it is left as it is: \(reason)"
        case .noSkyveFolder: "There is no Skyve folder to keep the Subscription queue in"
        case .companionModStaysSubscribed: "Skyve's Companion mod stays subscribed: it is what processes the Subscription queue"
        }
    }
}

extension Core {
    /// The **Subscription queue** as it reads now, from the **Skyve folder**, with the items
    /// waiting for Steam from this app's record of the queues it wrote. The record forgets an
    /// item here once Steam has finished it, as Skyve's pending lists do when its content
    /// reloads.
    public func subscriptionQueue() -> SubscriptionQueue {
        let queue = SubscriptionQueue(skyveFolder: roots.skyveFolder)
        guard queue.problem == nil else { return queue }
        let store = WrittenQueueStore(storage: roots.appStorage)
        // The app's own storage only; a record that can't be saved just stays as it was.
        try? store.update(gate: writeGate) { $0.kept(after: queue, isInstalled: isInstalled) }
        return queue.resolving(store.read() ?? WrittenQueue(), isInstalled: isInstalled)
    }

    /// Whether the Workshop item has a folder in the **Workshop folder**.
    func isInstalled(_ id: WorkshopID) -> Bool {
        FileManager.default.directoryExists(at: WorkshopFolder(roots: roots).folder(of: id))
    }

    /// What `change` would do to the **Subscription queue**. Nothing is written.
    public func subscriptionQueuePreview(_ change: SubscriptionQueueChange, keepingQueued: Bool = false) async -> SubscriptionQueuePreview {
        let processes = await processProbe.runningProcesses()
        let merge = SubscriptionQueueMerge(skyveFolder: roots.skyveFolder, change: change, keepingQueued: keepingQueued)
        let record = (WrittenQueueStore(storage: roots.appStorage).read() ?? WrittenQueue())
            .recording(merge.queue, over: merge.before, isInstalled: isInstalled)
        return SubscriptionQueuePreview(
            queue: merge.queue.resolving(record, isInstalled: isInstalled),
            write: merge.write,
            readOnlyReason: writeGate.readOnlyReason(while: processes)
        )
    }

    /// Makes `change` to the **Subscription queue**: reads `SubscriptionTransfer.xml`, merges
    /// the change in and writes it back atomically, or deletes it once both lists are empty, as
    /// Skyve does. A queue that would read the same isn't rewritten. An id already in the list
    /// the change targets is taken back out, as Skyve toggles it, unless `keepingQueued`,
    /// which leaves it queued.
    ///
    /// The queue as written is recorded in the app's own storage, so that once the
    /// **Companion mod** has processed it, its items read as waiting for Steam
    /// (``SubscriptionQueue/processedSubscribing``).
    ///
    /// It is written while the game runs too, as Skyve writes it: the **Companion mod** watches
    /// the file and processes it within seconds while the game runs, or at the next game start
    /// otherwise, which is how the app words it. Changes run one at a time with every other
    /// write. With the refusing ``WritePolicy``, which the app
    /// always has, it refuses and writes nothing.
    public func changeSubscriptionQueue(_ change: SubscriptionQueueChange, keepingQueued: Bool = false) async throws(SubscriptionQueueFailure) -> SubscriptionQueueOutcome {
        try await writeGate.serialWrites.run {
            await Result { () async throws(SubscriptionQueueFailure) in try await changeSubscriptionQueueNow(change, keepingQueued: keepingQueued) }
        }.get()
    }

    private func changeSubscriptionQueueNow(_ change: SubscriptionQueueChange, keepingQueued: Bool) async throws(SubscriptionQueueFailure) -> SubscriptionQueueOutcome {
        if change.unsubscribesCompanionMod { throw .companionModStaysSubscribed }
        do {
            try await writeGate.authorizeWrite(probe: processProbe, whileGameRuns: true)
        } catch {
            throw .write(error)
        }
        let folder = roots.skyveFolder
        guard FileManager.default.directoryExists(at: folder) else { throw .noSkyveFolder }
        let merge = SubscriptionQueueMerge(skyveFolder: folder, change: change, keepingQueued: keepingQueued)
        let file = folder.appending(path: SubscriptionQueue.transferFileName)
        if case .refused(let reason) = merge.write { throw .unreadable(reason: reason) }
        do throws(WriteFailure) {
            switch merge.write {
            case .unchanged, .refused:
                break
            case .rewritten(let data):
                try await writeGate.write([PlannedWrite(file: file, write: .rewritten(data))], probe: processProbe, whileGameRuns: true)
            case .deleted:
                try await writeGate.removeFile(file, probe: processProbe, whileGameRuns: true)
            }
        } catch {
            throw .write(error)
        }
        let store = WrittenQueueStore(storage: roots.appStorage)
        // The player's file is written; a record that can't be saved only loses the waiting state.
        try? store.update(gate: writeGate) { $0.recording(merge.queue, over: merge.before, isInstalled: isInstalled) }
        let queue = merge.queue.resolving(store.read() ?? WrittenQueue(), isInstalled: isInstalled)
        return SubscriptionQueueOutcome(queue: queue, write: merge.write, downloads: WorkshopSteamCommand.redownload(merge.newlySubscribing))
    }
}

/// One read of `SubscriptionTransfer.xml` with a change merged in, shared by the preview and
/// the change so both give the same result.
private struct SubscriptionQueueMerge {
    var change: SubscriptionQueueChange
    /// The queue `SubscriptionTransfer.xml` holds before the change.
    var before: SubscriptionQueue
    var queue: SubscriptionQueue
    var write: SubscriptionQueueWrite
    /// The ids the change adds to the subscribe list, which start downloading.
    var newlySubscribing: [WorkshopID] = []

    init(skyveFolder: URL, change: SubscriptionQueueChange, keepingQueued: Bool) {
        let subscribedInGame = SubscriptionQueue.subscribedInGame(in: skyveFolder)
        let existing = SubscriptionTransferFile.read(in: skyveFolder)
        before = SubscriptionQueue(file: (try? existing?.get()) ?? SubscriptionTransferFile(), subscribedInGame: subscribedInGame)
        self.change = keepingQueued ? change.normalized.leavingOut(before) : change.normalized
        if change.unsubscribesCompanionMod {
            queue = before
            write = .refused(reason: SubscriptionQueueFailure.companionModStaysSubscribed.message)
            return
        }
        let merged: SubscriptionTransferFile
        switch existing {
        case .failure(let error):
            before.problem = error.description
            queue = before
            write = .refused(reason: error.description)
            return
        case nil:
            merged = SubscriptionTransferFile().applying(self.change)
            write = merged.isEmpty ? .unchanged : .rewritten(merged.document)
        case .success(let file):
            merged = file.applying(self.change)
            write = merged == file ? .unchanged : merged.isEmpty ? .deleted : .rewritten(merged.document)
        }
        queue = SubscriptionQueue(file: merged, subscribedInGame: subscribedInGame)
        let before = Set((try? existing?.get())?.subscribeTo ?? [])
        newlySubscribing = queue.subscribing.filter { !before.contains($0.rawValue) }
    }
}

extension SubscriptionQueueChange {
    /// The items the change is about.
    public var ids: [WorkshopID] {
        switch self {
        case .subscribe(let ids), .unsubscribe(let ids): ids
        }
    }

    var unsubscribesCompanionMod: Bool {
        if case .unsubscribe(let ids) = self { ids.contains(CompanionMod.workshopID) } else { false }
    }

    /// The same change with id 0 and repeated ids left out, in order.
    var normalized: SubscriptionQueueChange {
        var seen: Set<WorkshopID> = []
        let ids = ids.filter { $0.rawValue != 0 && seen.insert($0).inserted }
        return with(ids)
    }

    /// The same change without the ids `queue` holds in the list it targets.
    func leavingOut(_ queue: SubscriptionQueue) -> SubscriptionQueueChange {
        let queued: Set<WorkshopID> = switch self {
        case .subscribe: Set(queue.subscribing)
        case .unsubscribe: Set(queue.unsubscribing)
        }
        return with(ids.filter { !queued.contains($0) })
    }

    private func with(_ ids: [WorkshopID]) -> SubscriptionQueueChange {
        switch self {
        case .subscribe: .subscribe(ids)
        case .unsubscribe: .unsubscribe(ids)
        }
    }
}

/// `SubscriptionTransfer.xml` in the **Skyve folder**: Skyve's `SubscriptionTransfer` class
/// as `XmlSerializer` writes it, each list of `<unsignedLong>`.
///
/// A missing element and an empty one differ: `nil` leaves the element out, an empty list
/// writes `<SubscribeTo />`, as `XmlSerializer` does for a `null` and an empty `List<ulong>`.
struct SubscriptionTransferFile: Equatable {
    var subscribeTo: [UInt64]?
    var unsubscribingFrom: [UInt64]?

    static let rootName = "SubscriptionTransfer"
    static let subscribeName = "SubscribeTo"
    static let unsubscribeName = "UnsubscribingFrom"
    static let idName = "unsignedLong"

    var isEmpty: Bool { (subscribeTo ?? []).isEmpty && (unsubscribingFrom ?? []).isEmpty }

    /// The file in `skyveFolder`, `nil` when it isn't there, or why it can't be read.
    static func read(in skyveFolder: URL) -> Result<SubscriptionTransferFile, SubscriptionTransferError>? {
        guard let data = try? Data(contentsOf: skyveFolder.appending(path: SubscriptionQueue.transferFileName)) else { return nil }
        return Result { () throws(SubscriptionTransferError) in try SubscriptionTransferFile(data: data) }
    }

    init(subscribeTo: [UInt64]? = nil, unsubscribingFrom: [UInt64]? = nil) {
        self.subscribeTo = subscribeTo
        self.unsubscribingFrom = unsubscribingFrom
    }

    init(data: Data) throws(SubscriptionTransferError) {
        let root: SerializedXML
        do { root = try SerializedXML(document: data) } catch { throw .invalidXML(error.description) }
        guard root.name == Self.rootName else { throw .unexpectedRoot(root.name) }
        subscribeTo = try Self.ids(in: root.child(named: Self.subscribeName))
        unsubscribingFrom = try Self.ids(in: root.child(named: Self.unsubscribeName))
    }

    private static func ids(in list: SerializedXML?) throws(SubscriptionTransferError) -> [UInt64]? {
        guard let list else { return nil }
        var ids: [UInt64] = []
        for element in list.children(named: idName) {
            let text = element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let id = UInt64(text) else { throw .notAnID(text) }
            ids.append(id)
        }
        return ids
    }

    /// The file with `change` merged in. A change with no ids leaves the file as it was. The
    /// list it targets is created when missing, as Skyve does; the other list loses the ids
    /// newly added, and stays missing when it was.
    func applying(_ change: SubscriptionQueueChange) -> SubscriptionTransferFile {
        guard !change.ids.isEmpty else { return self }
        var file = self
        switch change {
        case .subscribe(let ids):
            let (toggled, added) = Self.toggling(ids, in: subscribeTo)
            file.subscribeTo = toggled
            file.unsubscribingFrom = Self.removing(added, from: unsubscribingFrom)
        case .unsubscribe(let ids):
            let (toggled, added) = Self.toggling(ids, in: unsubscribingFrom)
            file.unsubscribingFrom = toggled
            file.subscribeTo = Self.removing(added, from: subscribeTo)
        }
        return file
    }

    /// The list with each id already in it taken out and each other id appended, as Skyve's
    /// toggle does, and the ids appended.
    private static func toggling(_ ids: [WorkshopID], in list: [UInt64]?) -> (list: [UInt64], added: [WorkshopID]) {
        let present = Set(list ?? [])
        let takenOut = Set(ids.map(\.rawValue).filter(present.contains))
        let added = ids.filter { !present.contains($0.rawValue) }
        return ((list ?? []).filter { !takenOut.contains($0) } + added.map(\.rawValue), added)
    }

    /// The list with every entry of each id taken out.
    private static func removing(_ ids: [WorkshopID], from list: [UInt64]?) -> [UInt64]? {
        let removed = Set(ids.map(\.rawValue))
        return list.map { $0.filter { !removed.contains($0) } }
    }

    /// The bytes Skyve writes: no namespace declarations, two-space indent, CRLF, no
    /// byte-order mark and no trailing newline.
    var document: Data {
        var children: [SerializedXML] = []
        for (name, ids) in [(Self.subscribeName, subscribeTo), (Self.unsubscribeName, unsubscribingFrom)] {
            guard let ids else { continue }
            children.append(.container(name, ids.map { .leaf(Self.idName, String($0)) }))
        }
        return SerializedXML.container(Self.rootName, children).document(lineEnding: .crlf)
    }
}

/// Why `SubscriptionTransfer.xml` can't be read.
enum SubscriptionTransferError: Error, Equatable, CustomStringConvertible {
    case invalidXML(String)
    case unexpectedRoot(String)
    case notAnID(String)

    var description: String {
        switch self {
        case .invalidXML(let reason): reason
        case .unexpectedRoot(let name): "its root element is <\(name)>, not <\(SubscriptionTransferFile.rootName)>"
        case .notAnID(let text): "\"\(text)\" is not a Workshop id"
        }
    }
}
