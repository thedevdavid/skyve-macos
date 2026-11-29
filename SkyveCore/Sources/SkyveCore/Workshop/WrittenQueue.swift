import Foundation
import Synchronization

/// The **Subscription queue** as this app last wrote it, plus the ids still waiting for Steam
/// from earlier writes. Kept in the app's own storage, `Workshop/WrittenQueue.json`, so that
/// once the **Companion mod** has processed the queue and deleted `SubscriptionTransfer.xml`,
/// an item it subscribed to reads as waiting for Steam's download, and one it unsubscribed
/// from as waiting for Steam to remove it. Skyve keeps the same state in memory until its
/// content reloads.
struct WrittenQueue: Codable, Equatable {
    var subscribing: [UInt64] = []
    var unsubscribing: [UInt64] = []

    var isEmpty: Bool { subscribing.isEmpty && unsubscribing.isEmpty }
}

/// The record's file in the app's own storage. Only this app writes it, through the
/// ``WriteGate``'s app-storage check. A record that doesn't decode reads as none.
struct WrittenQueueStore {
    var storage: URL?

    /// Every read-change-write of a record runs under this lock, so a queue read that drops
    /// what Steam has done never loses what a queue change records at the same time.
    private static let lock = Mutex(())

    /// The file's path inside the app's storage folder.
    static let relativePath = "Workshop/WrittenQueue.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    func read() -> WrittenQueue? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(WrittenQueue.self, from: data)
    }

    /// Reads the record (empty when there is none), changes it with `change`, and saves the
    /// result: removed when it is empty, left alone when it reads the same.
    func update(gate: WriteGate, _ change: (WrittenQueue) -> WrittenQueue) throws {
        try Self.lock.withLock { _ in
            let before = read() ?? WrittenQueue()
            let after = change(before)
            guard after != before else { return }
            guard let file else { throw OutsideAppStorage(file: URL(filePath: Self.relativePath)) }
            if after.isEmpty {
                try gate.removeFromAppStorage(file, in: storage)
                return
            }
            try gate.writeJSONToAppStorage(after, at: file, in: storage)
        }
    }
}

extension WrittenQueue {
    /// The ids this record says were queued and the **Companion mod** has processed, since
    /// `queue` no longer lists them in either direction, but Steam hasn't finished: a
    /// subscribe with no Workshop folder yet, an unsubscribe whose folder is still there.
    func waiting(after queue: SubscriptionQueue, isInstalled: (WorkshopID) -> Bool) -> (subscribing: [WorkshopID], unsubscribing: [WorkshopID]) {
        let queued = Set(queue.subscribing + queue.unsubscribing)
        let processed = { (ids: [UInt64]) in ids.map(WorkshopID.init(rawValue:)).filter { !queued.contains($0) } }
        return (processed(subscribing).filter { !isInstalled($0) }, processed(unsubscribing).filter(isInstalled))
    }

    /// The record kept after a queue read: what `queue` still lists, and what is waiting.
    func kept(after queue: SubscriptionQueue, isInstalled: (WorkshopID) -> Bool) -> WrittenQueue {
        let waiting = waiting(after: queue, isInstalled: isInstalled)
        let subscribing = Set(queue.subscribing.map(\.rawValue) + waiting.subscribing.map(\.rawValue))
        let unsubscribing = Set(queue.unsubscribing.map(\.rawValue) + waiting.unsubscribing.map(\.rawValue))
        return WrittenQueue(subscribing: self.subscribing.filter(subscribing.contains), unsubscribing: self.unsubscribing.filter(unsubscribing.contains))
    }

    /// The record after this app wrote `written`, the queue as it reads now, over `before`, the
    /// queue `SubscriptionTransfer.xml` held just before: the ids still waiting from earlier
    /// writes, unless the new queue lists them again, then the new queue.
    func recording(_ written: SubscriptionQueue, over before: SubscriptionQueue, isInstalled: (WorkshopID) -> Bool) -> WrittenQueue {
        let waiting = waiting(after: before, isInstalled: isInstalled)
        let listed = Set(written.subscribing + written.unsubscribing)
        return WrittenQueue(
            subscribing: (waiting.subscribing.filter { !listed.contains($0) } + written.subscribing).map(\.rawValue),
            unsubscribing: (waiting.unsubscribing.filter { !listed.contains($0) } + written.unsubscribing).map(\.rawValue)
        )
    }
}
