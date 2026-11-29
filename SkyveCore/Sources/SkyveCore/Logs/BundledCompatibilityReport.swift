import Foundation

/// `Skyve/CompatibilityReport.json` in the log bundle: the **Compatibility report** of what the
/// game loads now, its items at warning level and up, snoozed ones marked.
///
/// The JSON is this app's own, since the report's items aren't Skyve's: Skyve can't open it, and
/// this app's import of another player's report reads it beside Skyve's own.
struct BundledCompatibilityReport: Codable {
    struct Item: Codable {
        var packageName: String
        var workshopID: UInt64?
        var localPath: String?
        var category: String
        var severity: String
        var source: String
        var message: String
        var note: String?
        var related: [Related]
        var dlcs: [DLC]
        var action: String?
        var isSnoozed: Bool
    }

    struct Related: Codable {
        var workshopID: UInt64
        var name: String?
        var isInstalled: Bool
    }

    struct DLC: Codable {
        var id: UInt32
        var name: String?
    }

    /// The lowest severity bundled: Skyve's `Warning` level, 50.
    static let lowestSeverity = CompatibilitySeverity.warning

    var scope: String
    var snapshotImportedAt: Date?
    var catalogueDate: Date?
    var steamDetailsDate: Date?
    var items: [Item]

    init(_ report: CompatibilityReport) {
        scope = report.scope.rawValue
        snapshotImportedAt = report.snapshot?.importedAt
        catalogueDate = report.snapshot?.catalogueDate
        steamDetailsDate = report.steamDetailsDate
        items = report.items.filter { $0.severity >= Self.lowestSeverity }.map { item in
            var localPath: String?
            if case .local(let path) = item.package { localPath = path }
            return Item(
                packageName: item.packageName,
                workshopID: item.package.workshopID?.rawValue,
                localPath: localPath,
                category: item.category.rawValue,
                severity: item.severity.description,
                source: item.source.rawValue,
                message: item.message,
                note: item.note,
                related: item.related.map { Related(workshopID: $0.id.rawValue, name: $0.name, isInstalled: $0.isInstalled) },
                dlcs: item.dlcs.map { DLC(id: $0.id, name: $0.name) },
                action: item.action?.title,
                isSnoozed: item.isSnoozed
            )
        }
    }

    /// Reads the bundle's JSON back, with its dates as ``json`` writes them.
    static func decode(_ data: Data) throws -> BundledCompatibilityReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Self.self, from: data)
    }

    var json: String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(self)) ?? Data("{}".utf8), as: UTF8.self)
    }
}
