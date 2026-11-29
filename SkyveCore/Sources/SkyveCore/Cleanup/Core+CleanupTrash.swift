import Foundation

/// What ``Core/cleanUp(_:trash:)`` moved to the Trash, and what it left.
public struct CleanupOutcome: Sendable, Equatable {
    public var moved: [TrashedItem]
    /// The items it was asked to move but left where they are, each with the reason.
    public var failed: [UntrashedItem]
}

extension Core {
    /// Moves `items` to `trash`, for the cleanup and the cache reset. Nothing is deleted for
    /// good.
    ///
    /// The preview is computed again first, and an item is moved only when it is still listed
    /// there, inside the folder its kind belongs in:
    /// - a leftover Workshop folder in the **Workshop folder**;
    /// - a duplicate asset's removable copy or an unused local asset in `Addons/Assets`;
    /// - the **Companion mod**'s cache in the **Skyve folder**, and this app's caches in its
    ///   own storage folder.
    ///
    /// Wine Skyve's caches are never moved, since this app never changes a bottle. Every other
    /// item is left where it is and listed as failed. Nothing moves while Skyve.exe or the game
    /// runs; one that starts part way leaves the rest. With the refusing ``WritePolicy``, which
    /// the app always has, it refuses and moves nothing. The app passes ``SystemTrash``.
    public func cleanUp(_ items: [URL], trash: some Trash) async throws(WriteFailure) -> CleanupOutcome {
        try await writeGate.serialWrites.run {
            await Result { () async throws(WriteFailure) in try await cleanUpNow(items, trash: trash) }
        }.get()
    }

    private func cleanUpNow(_ items: [URL], trash: some Trash) async throws(WriteFailure) -> CleanupOutcome {
        let preview = await cleanupPreview()
        let assets = roots.gameData.appending(path: "Addons/Assets", directoryHint: .isDirectory)
        var allowed: [URL: URL] = [:]
        for folder in preview.leftoverFolders { allowed[folder.url.standardizedFileURL] = roots.workshop }
        for asset in preview.duplicateAssets.flatMap(\.removable) + preview.unusedLocalAssets.map(\.url) {
            allowed[asset.standardizedFileURL] = assets
        }
        for cache in preview.caches {
            switch cache.owner {
            case .companionMod: allowed[cache.url.standardizedFileURL] = roots.skyveFolder
            case .app: allowed[cache.url.standardizedFileURL] = roots.appStorage
            case .wineSkyve: break
            }
        }

        var failed: [UntrashedItem] = []
        var planned: [PlannedTrash] = []
        for item in items {
            if let folder = allowed[item.standardizedFileURL] {
                planned.append(PlannedTrash(item: item, allowedIn: folder))
            } else {
                failed.append(UntrashedItem(item: item, reason: "the cleanup preview doesn't list it now"))
            }
        }
        let moves = try await writeGate.moveToTrash(planned, trash: trash, probe: processProbe, whileGameRuns: false)
        return CleanupOutcome(moved: moves.moved, failed: failed + moves.failed)
    }
}
