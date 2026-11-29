import Foundation

/// Where a list of **Workshop ids** comes from, as Skyve's Utilities read them.
public enum WorkshopIDSource: Sendable, Hashable {
    /// A Workshop collection's link or id. Its items come from Steam's keyless
    /// `GetCollectionDetails`.
    case collection(link: String)
    /// A text file the player chose: each run of 8 to 20 digits.
    case textFile(URL)
    /// Text from the clipboard, read the same way as a text file.
    case clipboard(String)
    /// Prop & Tree Replacer's (BOB's) `BOB-config.xml`: every replacement it names.
    case bobConfig(URL)
    /// A Loading Screen Mod assets report (`.htm`): the assets it lists as missing.
    case missingAssetsReport(URL)
    /// A Loading Screen Mod assets report: the assets it lists as unused.
    case unusedAssetsReport(URL)
}

/// A list of Workshop items built from a ``WorkshopIDSource``, for Subscribe All and
/// Unsubscribe All.
public struct WorkshopIDList: Sendable, Equatable {
    public var source: WorkshopIDSource
    /// Each item once, in the order the source names it.
    public var items: [WorkshopListItem]
    /// Ids left out: blacklisted by the **Compatibility snapshot** or removed from the
    /// Workshop. Skyve drops these from a text file, the clipboard and a BOB config, but not
    /// from a collection or an assets report.
    public var dropped: [WorkshopID]
    /// Why Steam's item details couldn't be fetched, so titles may be missing.
    public var detailsProblem: String?

    public var ids: [WorkshopID] { items.map(\.id) }
}

/// One Workshop item in a ``WorkshopIDList``.
public struct WorkshopListItem: Sendable, Hashable, Identifiable {
    public var id: WorkshopID
    /// From Steam's item details, else the installed mod's name; `nil` when neither has one.
    public var title: String?
    /// A **Package** of this id is in the **Workshop folder**.
    public var isInstalled: Bool
}

/// Why a ``WorkshopIDList`` couldn't be built.
public enum WorkshopIDListError: Error, Sendable, Equatable {
    /// The text isn't a Workshop collection link or id.
    case notACollectionLink
    /// Steam has no such collection, or it holds no items.
    case emptyCollection
    /// The file can't be read, or is larger than Skyve reads (50 MB for an assets report).
    case unreadableFile(String)
    /// The file isn't a Loading Screen Mod assets report.
    case notAnAssetsReport
    /// Steam couldn't be reached for the collection.
    case steam(String)

    public var message: String {
        switch self {
        case .notACollectionLink: "That isn't a Workshop collection link or id"
        case .emptyCollection: "Steam lists no items in that collection"
        case .unreadableFile(let reason): "The file can't be read: \(reason)"
        case .notAnAssetsReport: "That file isn't a Loading Screen Mod assets report"
        case .steam(let reason): "Steam could not be reached: \(reason)"
        }
    }
}

extension Core {
    /// The Workshop items `source` names, with their titles from Steam's public item details.
    /// Nothing is written. Only a collection needs Steam: for the other sources a failed fetch
    /// leaves the titles to the saved details and says so.
    public func workshopIDList(_ source: WorkshopIDSource, using client: some SteamHTTPClient) async throws(WorkshopIDListError) -> WorkshopIDList {
        var ids = Self.unique(try await listedIDs(source, client: client))
        // Fetched for the list only and never saved: the saved copy's date says when the
        // installed packages were last checked.
        var detailsProblem: String?
        var fetched: [SteamPublishedFile] = []
        do {
            fetched = try await SteamWebAPI.publishedFiles(ids, client: client)
        } catch {
            detailsProblem = SteamWebAPI.message(for: error)
        }
        let saved = SteamDetailsStore(storage: roots.appStorage).read()?.files ?? []
        let details = Dictionary((saved + fetched).map { ($0.id, $0) }) { _, latest in latest }

        var dropped: [WorkshopID] = []
        if source.dropsUnusable {
            let blacklisted = Set(CompatibilityStore(storage: roots.appStorage).snapshotData()?.catalogue.blacklistedIDs ?? [])
            dropped = ids.filter { blacklisted.contains($0.rawValue) || details[$0]?.exists == false }
            let left = Set(dropped)
            ids.removeAll { left.contains($0) }
        }
        let library = await library()
        let items = ids.map { id in
            let package = library.package(.workshop(id))
            let title = details[id]?.title.flatMap { $0.isEmpty ? nil : $0 } ?? package?.mod?.name
            return WorkshopListItem(id: id, title: title, isInstalled: package != nil)
        }
        return WorkshopIDList(source: source, items: items, dropped: dropped, detailsProblem: detailsProblem)
    }

    /// Where Loading Screen Mod saves its reports, from `reportDir` in
    /// `LoadingScreenModRevisited.xml`. As Skyve does, a path inside another computer's game
    /// data folder is read inside this one's. `nil` when the file or setting isn't there.
    public func loadingScreenReportFolder() -> URL? {
        let file = roots.gameData.appending(path: "LoadingScreenModRevisited.xml")
        guard let data = try? Data(contentsOf: file),
              let document = try? XMLDocument(data: data),
              let path = try? document.nodes(forXPath: "/LoadingScreenModRevisited/reportDir").first?.stringValue,
              !path.isEmpty
        else { return nil }
        if let match = path.firstMatch(of: /(?i)Colossal Order[\\\/]Cities_Skylines[\\\/]/) {
            let rest = path[match.range.upperBound...].replacing("\\", with: "/")
            return roots.gameData.appending(path: String(rest), directoryHint: .isDirectory)
        }
        return URL(filePath: path, directoryHint: .isDirectory)
    }

    private func listedIDs(_ source: WorkshopIDSource, client: some SteamHTTPClient) async throws(WorkshopIDListError) -> [WorkshopID] {
        switch source {
        case .collection(let link):
            guard let id = WorkshopIDText.collection(inLink: link) else { throw .notACollectionLink }
            let children: [WorkshopID]
            do {
                children = try await SteamWebAPI.collectionChildren(id, client: client)
            } catch {
                throw .steam(SteamWebAPI.message(for: error))
            }
            guard !children.isEmpty else { throw .emptyCollection }
            return children
        case .clipboard(let text):
            return WorkshopID.ids(in: text)
        case .textFile(let url):
            return WorkshopID.ids(in: try Self.text(of: url))
        case .bobConfig(let url):
            return WorkshopIDText.bobConfig(try Self.text(of: url))
        case .missingAssetsReport(let url), .unusedAssetsReport(let url):
            let text = try Self.text(of: url, atMost: WorkshopIDText.reportSizeLimit)
            guard WorkshopIDText.isAssetsReport(text) else { throw .notAnAssetsReport }
            return source == .missingAssetsReport(url) ? WorkshopIDText.missingAssets(in: text) : WorkshopIDText.unusedAssets(in: text)
        }
    }

    /// The file's text: UTF-8, or the encoding its byte-order mark names, as .NET's
    /// `File.ReadAllText` reads it.
    private static func text(of url: URL, atMost limit: Int? = nil) throws(WorkshopIDListError) -> String {
        let data: Data
        do {
            if let limit, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
                throw WorkshopIDListError.unreadableFile("it is larger than \(limit / 1024 / 1024) MB")
            }
            data = try Data(contentsOf: url)
        } catch let error as WorkshopIDListError {
            throw error
        } catch {
            throw .unreadableFile(error.localizedDescription)
        }
        if data.starts(with: [0xFF, 0xFE]) { return String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? "" }
        if data.starts(with: [0xFE, 0xFF]) { return String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? "" }
        return String(decoding: data.droppingByteOrderMark, as: UTF8.self)
    }

    private static func unique(_ ids: [WorkshopID]) -> [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return ids.filter { $0.rawValue != 0 && seen.insert($0).inserted }
    }
}

extension WorkshopIDSource {
    /// Skyve groups a text file's, the clipboard's and a BOB config's ids, which drops the
    /// blacklisted and removed items; a collection and an assets report keep every item.
    var dropsUnusable: Bool {
        switch self {
        case .textFile, .clipboard, .bobConfig: true
        case .collection, .missingAssetsReport, .unusedAssetsReport: false
        }
    }
}

/// Skyve's readers of the ids in the files other tools write.
enum WorkshopIDText {
    /// Skyve reads no assets report larger than this.
    static let reportSizeLimit = 50 * 1024 * 1024

    /// The id in a collection link, or the id typed alone, as Skyve's collection field reads it.
    static func collection(inLink link: String) -> WorkshopID? {
        let pattern = /^(?:https:\/\/steamcommunity\.com\/(?:(?:sharedfiles)|(?:workshop))\/filedetails\/\?id=)?(\d{8,20})/
        guard let match = link.trimmingCharacters(in: .whitespacesAndNewlines).firstMatch(of: pattern) else { return nil }
        return UInt64(match.output.1).map(WorkshopID.init(rawValue:))
    }

    /// Every `<id>.<name>` a BOB config names between `>` and `<` or in quotes.
    static func bobConfig(_ text: String) -> [WorkshopID] {
        text.matches(of: /[>"](\d{8,20})\.(.+?)[<"]/).compactMap { UInt64($0.output.1).map(WorkshopID.init(rawValue:)) }
    }

    /// Whether any line is one of Loading Screen Mod's missing or unused asset links. Skyve's
    /// pattern, copied as it is: its `|` splits the whole pattern, so any line with a
    /// `data-lomtag="missing` tag passes.
    static func isAssetsReport(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { line in
            line.contains(/data-lomtag="(missing.*?)|(unused)".+?href="(.+?(\d+))">(.+?)<\/a>/)
        }
    }

    /// The id of each line's first missing asset link (any `missing…` tag), in order.
    static func missingAssets(in text: String) -> [WorkshopID] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            line.firstMatch(of: /data-lomtag="missing.*?".+?href="(.+?(\d+))">(.+?)<\/a>/).flatMap { UInt64($0.output.2) }
        }
        .map(WorkshopID.init(rawValue:))
    }

    /// The id of each line's first unused asset link, in order.
    static func unusedAssets(in text: String) -> [WorkshopID] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            line.firstMatch(of: /data-lomtag="unused".+?href="(.+?(\d+))">(.+?)<\/a>/).flatMap { UInt64($0.output.2) }
        }
        .map(WorkshopID.init(rawValue:))
    }
}
