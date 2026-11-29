import Foundation

/// The Workshop items subscribed now, as far as the local files tell: the **Companion mod**'s
/// last `SubscriptionList.txt`, else Steam's **Workshop record**.
struct SubscribedItems {
    /// The items the Companion mod last reported, else those the record lists.
    var reported: Set<WorkshopID>
    /// Every item either lists, which the cleanup keeps.
    var kept: Set<WorkshopID>

    /// `nil` when neither can be read.
    init?(roots: Roots, queue: SubscriptionQueue) {
        let recorded = WorkshopRecord(contentsOf: WorkshopRecord.file(forWorkshop: roots.workshop)).map { Set($0.items.keys) }
        if let inGame = queue.subscribedInGame.map(Set.init) {
            reported = inGame
            kept = inGame.union(recorded ?? [])
        } else if let recorded {
            reported = recorded
            kept = recorded
        } else {
            return nil
        }
    }

    /// Subscribed items with no folder in the **Workshop folder**, unless the queue
    /// unsubscribes from them, in id order. Skyve's cleanup and Download All fetch these.
    func notDownloaded(installed: Set<WorkshopID>, queue: SubscriptionQueue) -> [WorkshopID] {
        reported.subtracting(installed).subtracting(queue.unsubscribing).sorted()
    }
}
