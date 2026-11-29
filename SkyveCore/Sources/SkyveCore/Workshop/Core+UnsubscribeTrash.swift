import Foundation

extension Core {
    /// Moves the Workshop folders of items the **Subscription queue** unsubscribes from to
    /// `trash`, for Skyve's ForceDownloadAndDeleteAsSoonAsRequested setting, which removes an
    /// item's folder as soon as the player unsubscribes from it. Nothing is deleted for good.
    ///
    /// The queue is read again in the same turn as the move: an id moves only while it is queued
    /// to unsubscribe, and never a **Required mod**. An id with no folder is skipped. Nothing
    /// moves while Skyve.exe or the game runs, and in **Read-only mode** it refuses. The app
    /// passes ``SystemTrash``.
    public func moveUnsubscribingToTrash(_ ids: [WorkshopID], trash: some Trash) async throws(WriteFailure) -> LibraryTrashOutcome {
        try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await moveUnsubscribingToTrashNow(ids, trash: trash) }
        }.get()
    }

    private func moveUnsubscribingToTrashNow(_ ids: [WorkshopID], trash: some Trash) async throws(WriteFailure) -> LibraryTrashOutcome {
        try await writeGate.authorizeWrite(probe: processProbe, whileGameRuns: false)
        let unsubscribing = Set(SubscriptionQueue(skyveFolder: roots.skyveFolder).unsubscribing)
        let packages = LibraryScan(roots: roots).library().packages
        var planned: [PlannedTrash] = []
        var failed: [UntrashedItem] = []
        for id in ids {
            guard let package = packages.first(where: { $0.id == .workshop(id) }) else { continue }
            if !unsubscribing.contains(id) {
                failed.append(UntrashedItem(item: package.folder, reason: "it isn't queued to unsubscribe"))
            } else if package.isRequired {
                failed.append(UntrashedItem(item: package.folder, reason: "it is a required mod, which must stay installed"))
            } else {
                planned.append(PlannedTrash(item: package.folder, allowedIn: roots.workshop))
            }
        }
        let moves = try await writeGate.moveToTrash(planned, trash: trash, probe: processProbe, whileGameRuns: false)
        return LibraryTrashOutcome(moved: moves.moved, failed: failed + moves.failed)
    }
}
