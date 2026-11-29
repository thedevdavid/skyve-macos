import Foundation

/// The Steam user who published a Workshop item.
public struct WorkshopAuthor: Sendable, Hashable {
    /// The author's 64-bit Steam user id.
    public var userID: UInt64
    /// The name the **Compatibility snapshot**'s catalogue gives the author, or `nil` when it
    /// doesn't list them. Looking a name up needs Skyve's server or a key, which the app never
    /// uses.
    public var name: String?

    /// The author's Steam community page.
    public var pageURL: URL { URL(string: "https://steamcommunity.com/profiles/\(userID)")! }
}

extension Core {
    /// The author of each Workshop item the imported **Compatibility snapshot** knows, by
    /// **Workshop id**: from Wine Skyve's cache of Steam's item details, else from the
    /// catalogue's entry. Empty when no snapshot is imported.
    public func workshopAuthors() async -> [WorkshopID: WorkshopAuthor] {
        guard let data = CompatibilityStore(storage: roots.appStorage).snapshotData() else { return [:] }
        let names = Dictionary(data.catalogue.authors.map { ($0.id, $0.name) }) { first, _ in first }
        var ids: [WorkshopID: UInt64] = [:]
        for entry in data.catalogue.packages where entry.authorID != 0 { ids[entry.id] = entry.authorID }
        for (id, item) in data.steamMods?.items ?? [:] where item.authorID != 0 { ids[id] = item.authorID }
        return ids.mapValues { userID in
            WorkshopAuthor(userID: userID, name: names[userID].flatMap { $0.isEmpty ? nil : $0 })
        }
    }
}
