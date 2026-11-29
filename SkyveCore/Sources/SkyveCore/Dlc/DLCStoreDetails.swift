import Foundation
import Synchronization

/// What the Steam store says about one DLC, as last fetched from its keyless `appdetails`.
public struct DLCStoreDetails: Codable, Sendable, Equatable {
    public var id: UInt32
    /// Its name on the store page.
    public var name: String?
    /// The store's short description as plain text: tags removed, entities decoded.
    public var summary: String?
    public var isFree: Bool
    /// The price as the store formats it in its own currency, such as `$4.99`, or `nil` when
    /// it shows none, as for a free DLC or one the store doesn't sell in the player's region.
    public var price: String?
    /// The price before a discount, such as `$9.99`, only while the store shows one.
    public var priceBeforeDiscount: String?
    /// The release day, read as Skyve reads the store's `d MMM, yyyy`.
    public var releaseDate: Date?
    /// For a DLC that isn't out yet, the store's own words, such as `Coming soon` or `Q3 2025`,
    /// or `TBD` when it has none, as Skyve shows it.
    public var expectedRelease: String?

    public init(
        id: UInt32, name: String?, summary: String?, isFree: Bool, price: String?,
        priceBeforeDiscount: String?, releaseDate: Date?, expectedRelease: String?
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.isFree = isFree
        self.price = price
        self.priceBeforeDiscount = priceBeforeDiscount
        self.releaseDate = releaseDate
        self.expectedRelease = expectedRelease
    }

    /// The DLC's page on the Steam store.
    public var storePage: URL { Self.storePage(of: id) }

    public static func storePage(of id: UInt32) -> URL {
        URL(string: "https://store.steampowered.com/app/\(id)")!
    }
}

/// The store data last fetched, saved in the app's own storage.
struct DLCStoreRecord: Codable, Sendable, Equatable {
    var fetchedAt: Date
    /// The game's DLCs as the store lists them on the game's own page, or `nil` before the
    /// game's page was fetched.
    var gameDLCs: [UInt32]?
    /// Every DLC fetched so far, at most one per app id, from its latest fetch.
    var details: [DLCStoreDetails]

    func details(of id: UInt32) -> DLCStoreDetails? {
        details.first { $0.id == id }
    }
}

/// The Steam store's keyless `appdetails`, which the shipped Skyve asks the same way: one app
/// per request, in English.
enum SteamStoreAPI {
    static let appDetails = URL(string: "https://store.steampowered.com/api/appdetails")!

    static func query(_ id: UInt32) -> [URLQueryItem] {
        [URLQueryItem(name: "appids", value: String(id)), URLQueryItem(name: "l", value: "english")]
    }

    /// One app as the store describes it.
    struct App: Sendable, Equatable {
        var details: DLCStoreDetails
        /// The DLC app ids, on a game's page.
        var dlcs: [UInt32]
    }

    /// The app `id` in a response, or `nil` when the store has no page for it (`success` is
    /// false). A field of the wrong type reads as missing. A body that isn't a JSON object of
    /// apps throws.
    static func app(_ id: UInt32, in data: Data) throws -> App? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SteamWebAPIError.unreadableResponse
        }
        guard let entry = root[String(id)] as? [String: Any], entry["success"] as? Bool == true,
              let app = entry["data"] as? [String: Any]
        else { return nil }

        let price = app["price_overview"] as? [String: Any]
        let finalPrice = (price?["final_formatted"] as? String).flatMap(\.nonEmpty)
        let discount = (price?["discount_percent"] as? NSNumber)?.intValue ?? 0
        let release = app["release_date"] as? [String: Any]
        let releaseText = (release?["date"] as? String)?.trimmingCharacters(in: .whitespaces)
        let comingSoon = release?["coming_soon"] as? Bool ?? false
        let dlcs = (app["dlc"] as? [Any] ?? []).compactMap { ($0 as? NSNumber).flatMap { UInt32(exactly: $0.int64Value) } }
        return App(
            details: DLCStoreDetails(
                id: id,
                name: (app["name"] as? String).flatMap(\.nonEmpty),
                summary: (app["short_description"] as? String).map(plainText).flatMap(\.nonEmpty),
                isFree: app["is_free"] as? Bool ?? false,
                price: finalPrice,
                priceBeforeDiscount: discount > 0 ? (price?["initial_formatted"] as? String).flatMap(\.nonEmpty) : nil,
                releaseDate: comingSoon ? nil : releaseText.flatMap(releaseDay),
                expectedRelease: comingSoon ? releaseText.flatMap(\.nonEmpty) ?? "TBD" : nil
            ),
            dlcs: dlcs
        )
    }

    /// The store's release day, such as `10 Mar, 2015`, as a date at midnight UTC.
    static func releaseDay(_ text: String) -> Date? {
        try? Date(text, strategy: Date.ParseStrategy(
            format: "\(day: .defaultDigits) \(month: .abbreviated), \(year: .defaultDigits)",
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: .gmt
        ))
    }

    /// HTML as plain text: line breaks for `<br>`, other tags dropped, entities decoded.
    static func plainText(_ html: String) -> String {
        var text = html.replacing(/<br\s*\/?>/.ignoresCase(), with: "\n")
        text = text.replacing(/<[^>]*>/, with: "")
        let named = ["&quot;": "\"", "&apos;": "'", "&#39;": "'", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (entity, character) in named { text = text.replacing(entity, with: character) }
        text = text.replacing(/&#(x?)([0-9A-Fa-f]+);/) { match in
            let value = UInt32(match.output.2, radix: match.output.1.isEmpty ? 10 : 16)
            return value.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.output.0)
        }
        // Last, so `&amp;lt;` reads as `&lt;`, not `<`.
        text = text.replacing("&amp;", with: "&")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Where the core keeps the store data: `<storage>/Dlc/StoreDetails.json` in the app's own
/// storage folder, written through the ``WriteGate``'s app-storage check and replaced
/// atomically. A file that doesn't decode reads as none, and the data is fetched again.
struct DLCStoreRecordFile {
    var storage: URL?

    static let relativePath = "Dlc/StoreDetails.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    /// One save at a time in this process, so two refreshes can't drop each other's details.
    private static let saving = Mutex(())

    func read() -> DLCStoreRecord? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(DLCStoreRecord.self, from: data)
    }

    /// Saves `details`, fetched at `now`, over the DLCs they name, keeping the others, and the
    /// game's DLC list when `gameDLCs` is given. Returns what was saved.
    @discardableResult
    func save(_ details: [DLCStoreDetails], gameDLCs: [UInt32]?, fetchedAt now: Date, gate: WriteGate) throws -> DLCStoreRecord {
        guard let file else { throw SteamDetailsStoreError.noAppStorage }
        return try Self.saving.withLock { _ in
            let previous = read()
            let fetched = Set(details.map(\.id))
            let kept = (previous?.details ?? []).filter { !fetched.contains($0.id) }
            let record = DLCStoreRecord(
                fetchedAt: now,
                gameDLCs: gameDLCs ?? previous?.gameDLCs,
                details: (kept + details).sorted { $0.id < $1.id }
            )
            try gate.writeJSONToAppStorage(record, at: file, in: storage)
            return record
        }
    }
}
