import Foundation

/// Steam's public details of the installed Workshop items, as last fetched, read from the one
/// copy in ``SteamDetailsStore``.
struct WorkshopDetails: Equatable {
    var checkedAt: Date
    /// The items Steam returned details for, and those it says are gone from the Workshop, by
    /// **Workshop id**.
    var items: [String: Item]

    func item(_ id: WorkshopID) -> Item? {
        items[id.description]
    }

    enum Item: Equatable {
        /// On the Workshop, last updated at `timeUpdated`, with `fileSize` bytes of files when
        /// Steam says.
        case published(title: String, timeUpdated: Date, fileSize: Int64?)
        /// Gone from the Workshop: Steam answers with a `result` Skyve reads as removed.
        case removed

        var title: String? {
            if case .published(let title, _, _) = self { title } else { nil }
        }
    }

    init(_ details: SteamDetails) {
        checkedAt = details.fetchedAt
        items = [:]
        for file in details.files {
            if file.isRemoved {
                items[file.id.description] = .removed
            } else if file.exists, let updated = file.timeUpdated {
                items[file.id.description] = .published(title: file.title ?? "", timeUpdated: updated, fileSize: file.fileSize)
            }
        }
    }
}
