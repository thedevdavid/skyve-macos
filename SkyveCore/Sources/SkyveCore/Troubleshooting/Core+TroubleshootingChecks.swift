import Foundation

/// What Skyve checks before a **Troubleshooting session** starts, so the player first fixes
/// what needs no session: items the **Compatibility report** says need action, and Workshop
/// downloads that don't match the Workshop.
public struct TroubleshootingChecks: Sendable, Equatable {
    /// The **Current playset**'s packages with an item that needs action, the report's most
    /// severe level, as Skyve counts those above its warning level.
    public var packagesNeedingAction: [Package.ID]
    /// The **Current playset**'s Workshop packages whose folder doesn't hold as many bytes as
    /// Steam's item details give, as Skyve's strict check judges a broken download. Only
    /// checked for causes that look for an **Included** item.
    public var brokenDownloads: [BrokenDownload]
}

/// A Workshop **Package** whose folder size differs from the size Steam's item details give.
public struct BrokenDownload: Sendable, Hashable, Identifiable {
    public var id: WorkshopID
    public var name: String
    public var serverSize: Int64
    public var localSize: Int64
}

/// What ``Core/cleanRedownload(_:trash:)`` did.
public struct CleanRedownload: Sendable, Equatable {
    public var trash: LibraryTrashOutcome
    /// The Steam commands that download the moved packages again, for the app to run.
    public var downloads: [WorkshopSteamCommand]
}

extension Core {
    /// What to offer before a session with this cause starts. It writes nothing and fetches
    /// nothing: the sizes come from Steam's item details last saved in the app's storage.
    public func troubleshootingChecks(_ cause: TroubleshootingCause) async -> TroubleshootingChecks {
        let report = await compatibilityReport(scope: .currentPlayset)
        let needingAction = Set(report.items.filter { !$0.isSnoozed && $0.severity == .critical }.map(\.package))
        guard cause != .leftOutItem else {
            return TroubleshootingChecks(packagesNeedingAction: needingAction.sorted(by: Self.order), brokenDownloads: [])
        }
        let library = await library()
        let playset = PlaysetsReader(roots: roots, library: LibraryIndex(library)).read().current
        let inPlayset = Set((playset?.mods.compactMap(\.package) ?? []) + (playset?.assets.compactMap(\.package) ?? []))
        let details = SteamDetailsStore(storage: roots.appStorage).read().map(WorkshopDetails.init)
        let broken = library.packages.compactMap { package -> BrokenDownload? in
            guard let id = package.id.workshopID, inPlayset.contains(package.id), !package.isRequired,
                  case .published(let title, _, let serverSize?)? = details?.item(id),
                  serverSize > 0, package.size > 0, serverSize != package.size
            else { return nil }
            return BrokenDownload(id: id, name: package.mod?.name ?? (title.isEmpty ? id.description : title), serverSize: serverSize, localSize: package.size)
        }
        return TroubleshootingChecks(packagesNeedingAction: needingAction.sorted(by: Self.order), brokenDownloads: broken.sorted { $0.id < $1.id })
    }

    /// Skyve's clean re-download: moves each package's folder out of the **Workshop folder**
    /// to `trash`, never deleting it for good, then gives the Steam commands that download
    /// the ones moved again. In **Read-only mode**, or while Skyve.exe or the game runs, it
    /// refuses and moves nothing.
    public func cleanRedownload(_ ids: [WorkshopID], trash: some Trash) async throws(WriteFailure) -> CleanRedownload {
        let outcome = try await moveToTrash(ids.map { .package(.workshop($0)) }, trash: trash)
        let moved = Set(outcome.moved.map { $0.original.lastPathComponent })
        return CleanRedownload(trash: outcome, downloads: WorkshopSteamCommand.redownload(ids.filter { moved.contains($0.description) }))
    }

    private static func order(_ a: Package.ID, _ b: Package.ID) -> Bool {
        String(describing: a) < String(describing: b)
    }
}
