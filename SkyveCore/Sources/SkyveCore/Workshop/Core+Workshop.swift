import Foundation

/// The Workshop **Packages** that are **Out of date**, and the **Subscription queue**.
public struct WorkshopUpdates: Sendable, Equatable {
    /// The installed Workshop packages that are **Out of date**, by **Workshop id**. Each id
    /// appears once, however its folder path is spelled.
    public var outOfDate: [OutOfDatePackage]
    /// Steam's Workshop record says it has updates or downloads waiting for the game
    /// (`NeedsUpdate` or `NeedsDownload`).
    public var steamHasPendingDownloads: Bool
    /// When Steam's public item details were last fetched, or `nil` when they never were.
    public var serverCheckedAt: Date?
    public var queue: SubscriptionQueue
    /// Subscribed items that aren't in the **Workshop folder**, in id order, which Download All
    /// asks Steam for.
    public var notDownloaded: [WorkshopID]

    public func outOfDatePackage(_ id: WorkshopID) -> OutOfDatePackage? {
        outOfDate.first { $0.id == id }
    }
}

/// One installed Workshop **Package** that is **Out of date**.
public struct OutOfDatePackage: Sendable, Equatable, Identifiable {
    public var id: WorkshopID
    /// The item's title from Steam's public item details, when they were fetched.
    public var title: String?
    /// Why it is **Out of date**; never empty.
    public var reasons: [OutOfDateReason]

    /// Whether asking Steam to download it again can help: not for an item gone from the
    /// Workshop.
    public var canRedownload: Bool {
        !reasons.contains(.removedFromWorkshop)
    }
}

/// Why a Workshop **Package** is **Out of date**.
public enum OutOfDateReason: Sendable, Hashable {
    /// Steam's Workshop record holds a newer manifest than the downloaded one.
    case newerManifest
    /// Steam's public item details say the item was updated after the newest file in its
    /// folder was written. The second check, used only when the record says nothing.
    case updatedOnServer(serverUpdated: Date, newestLocalFile: Date)
    /// Steam's public item details give the item more bytes than its folder holds, so the
    /// download stopped part way. Checked only when the two above say nothing; Skyve too checks
    /// the size only when the item wasn't updated after its files.
    case partiallyDownloaded(serverSize: Int64, localSize: Int64)
    /// Steam's public item details say the item is gone from the Workshop, as when its author
    /// removed it. It is then the only reason, since there is nothing left to download.
    case removedFromWorkshop
}

extension Core {
    /// The **Out of date** Workshop packages and the **Subscription queue**, read from Steam's
    /// Workshop record, the **Workshop folder**, the **Skyve folder** and the item details
    /// last saved in the app's storage. Nothing is fetched.
    public func workshopUpdates() async -> WorkshopUpdates {
        workshopUpdates(details: SteamDetailsStore(storage: roots.appStorage).read().map(WorkshopDetails.init))
    }

    /// Fetches Steam's public item details for every installed Workshop package, saves them in
    /// the app's storage, and returns the updates they give.
    ///
    /// The only network request the Workshop area makes, to Steam's keyless
    /// `GetPublishedFileDetails`. The app calls it on launch and when the player asks, never on
    /// a timer. A failed request throws and leaves the saved details as they were.
    public func refreshWorkshopUpdates(using client: some SteamHTTPClient, now: Date = .now) async throws -> WorkshopUpdates {
        let files = try await SteamWebAPI.publishedFiles(WorkshopFolder(roots: roots).installedIDs(), client: client)
        let saved = try SteamDetailsStore(storage: roots.appStorage).save(files, fetchedAt: now, gate: writeGate)
        return workshopUpdates(details: WorkshopDetails(saved))
    }

    private func workshopUpdates(details: WorkshopDetails?) -> WorkshopUpdates {
        let record = WorkshopRecord(contentsOf: WorkshopRecord.file(forWorkshop: roots.workshop))
        let folder = WorkshopFolder(roots: roots)

        var outOfDate: [OutOfDatePackage] = []
        for id in folder.installedIDs() {
            let server = details?.item(id)
            var reasons: [OutOfDateReason] = []
            if server == .removed {
                reasons.append(.removedFromWorkshop)
            } else if let item = record?.items[id], let manifest = item.manifest, let latest = item.latestManifest, manifest != latest {
                reasons.append(.newerManifest)
            } else if case .published(_, let serverUpdated, let serverSize) = server {
                let local = folder.contents(of: id)
                if let newest = local.newestFile, newest < serverUpdated {
                    reasons.append(.updatedOnServer(serverUpdated: serverUpdated, newestLocalFile: newest))
                } else if let serverSize, serverSize > 0, local.totalSize < serverSize {
                    reasons.append(.partiallyDownloaded(serverSize: serverSize, localSize: local.totalSize))
                }
            }
            if !reasons.isEmpty {
                outOfDate.append(OutOfDatePackage(id: id, title: server?.title, reasons: reasons))
            }
        }

        let queue = subscriptionQueue()
        return WorkshopUpdates(
            outOfDate: outOfDate,
            steamHasPendingDownloads: record.map { $0.state.needsUpdate || $0.state.needsDownload } ?? false,
            serverCheckedAt: details?.checkedAt,
            queue: queue,
            notDownloaded: SubscribedItems(roots: roots, queue: queue)?.notDownloaded(installed: Set(folder.installedIDs()), queue: queue) ?? []
        )
    }
}

/// The installed Workshop packages, by **Workshop id** only.
struct WorkshopFolder {
    var roots: Roots

    /// Every subfolder named by a **Workshop id**, once each, in id order.
    func installedIDs() -> [WorkshopID] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: roots.workshop.path(percentEncoded: false))) ?? []
        return Set(names.compactMap { name in
            WorkshopID(name).flatMap { FileManager.default.directoryExists(at: folder(of: $0)) ? $0 : nil }
        }).sorted()
    }

    func folder(of id: WorkshopID) -> URL {
        roots.workshop.appending(path: id.description, directoryHint: .isDirectory)
    }

    /// When the newest file in the package's folder was last written, and the size of every
    /// file in it and its subfolders, hidden ones too, as Skyve judges both.
    func contents(of id: WorkshopID) -> FolderContents {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        var contents = FolderContents(newestFile: nil, totalSize: 0)
        guard let enumerator = FileManager.default.enumerator(at: folder(of: id), includingPropertiesForKeys: keys) else { return contents }
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            contents.totalSize += Int64(values.fileSize ?? 0)
            if let date = values.contentModificationDate {
                contents.newestFile = max(contents.newestFile ?? date, date)
            }
        }
        return contents
    }

    struct FolderContents {
        var newestFile: Date?
        var totalSize: Int64
    }
}

extension Array {
    /// The elements in consecutive slices of at most `count`, in order.
    func chunks(ofCount count: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: self.count, by: count).map { self[$0..<Swift.min($0 + count, self.count)] }
    }
}
