import Foundation

/// Steam's local Workshop record for the game, `appworkshop_255710.acf`, next to the
/// `content` folder that holds the **Workshop folder**.
struct WorkshopRecord: Sendable {
    var state: WorkshopRecordState
    var items: [WorkshopID: WorkshopItem]

    static func file(forWorkshop workshop: URL) -> URL {
        workshop.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "appworkshop_\(SteamLibraries.gameAppID).acf")
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let root = KeyValues(parsing: String(decoding: data, as: UTF8.self))
        guard let record = root["AppWorkshop"] else { return nil }

        state = WorkshopRecordState(
            needsUpdate: record["NeedsUpdate"]?.value == "1",
            needsDownload: record["NeedsDownload"]?.value == "1"
        )

        let installed = Self.entries(record["WorkshopItemsInstalled"])
        let details = Self.entries(record["WorkshopItemDetails"])
        var items: [WorkshopID: WorkshopItem] = [:]
        for id in Set(installed.keys).union(details.keys) {
            let installed = installed[id]
            let details = details[id]
            items[id] = WorkshopItem(
                subscription: .subscribed,
                manifest: Self.number(installed?["manifest"]) ?? Self.number(details?["manifest"]),
                latestManifest: Self.number(details?["latest_manifest"]),
                timeUpdated: Self.date(installed?["timeupdated"]) ?? Self.date(details?["timeupdated"]),
                latestTimeUpdated: Self.date(details?["latest_timeupdated"])
            )
        }
        self.items = items
    }

    private static func entries(_ section: KeyValues?) -> [WorkshopID: KeyValues] {
        var result: [WorkshopID: KeyValues] = [:]
        for entry in section?.entries ?? [] {
            if let id = WorkshopID(entry.key) { result[id] = entry.value }
        }
        return result
    }

    private static func number(_ value: KeyValues?) -> UInt64? {
        value?.value.flatMap { UInt64($0) }
    }

    private static func date(_ value: KeyValues?) -> Date? {
        number(value).map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}
