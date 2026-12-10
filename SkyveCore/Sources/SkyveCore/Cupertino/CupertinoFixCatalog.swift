import Foundation

/// The **Fix catalog**: what each of Cupertino's fixes and mod advisories is, as Cupertino
/// embeds it in its DLL as `Cupertino.fixcatalog.json`.
///
/// It only describes the rows of a **Cupertino report**, matched by id; it never adds or drops
/// one. It comes from the installed Cupertino, which may be newer than the one that wrote the
/// report, so an id it doesn't list is shown as the id alone. It is read as tolerantly as the
/// report: unknown fields are ignored and an entry of the wrong shape is skipped on its own.
public struct CupertinoFixCatalog: Sendable, Equatable {
    /// The DLL in Cupertino's local mod folder that embeds the catalog.
    static let dllName = "Cupertino.dll"
    /// The catalog's resource name in ``dllName``.
    static let resourceName = "Cupertino.fixcatalog.json"

    private var fixes: [String: Entry]
    private var advisories: [String: Entry]

    /// What the catalog says about a fix in the report, if it lists it.
    public func entry(for fix: CupertinoReport.Fix) -> Entry? {
        fixes[fix.id]
    }

    /// What the catalog says about a mod advisory in the report, `advisory.<id>`, if it lists it.
    public func entry(for check: CupertinoReport.Check) -> Entry? {
        guard check.isModAdvisory else { return nil }
        return advisories[String(check.name.dropFirst(CupertinoReport.Check.advisoryPrefix.count))]
    }

    /// One fix or mod advisory, as the catalog describes it.
    public struct Entry: Sendable, Equatable {
        public var title: String
        /// What the fix does, or what the advisory warns of.
        public var description: String?
        public var severity: Severity?
        /// The Workshop mods it is about.
        public var targetWorkshopIDs: [WorkshopID]
        /// Where Cupertino's author found the problem, when it is a web link.
        public var evidence: URL?
    }

    /// How bad the problem a fix or advisory is about is, named as Cupertino names it.
    public enum Severity: Sendable, Hashable {
        case minor
        case major
        case critical
        /// A severity this app doesn't know, as written.
        case other(String)

        init(_ name: String) {
            self = switch name {
            case "minor": .minor
            case "major": .major
            case "critical": .critical
            default: .other(name)
            }
        }
    }
}

extension CupertinoFixCatalog {
    /// Reads the catalog from its bytes; `nil` when they aren't a JSON object.
    init?(parsing bytes: some Collection<UInt8>) {
        guard let json = try? NewtonsoftJSON(parsing: bytes), case .object = json else { return nil }
        fixes = Self.entries(json["fixes"]) { $0["description"]?.string }
        advisories = Self.entries(json["advisories"]) { $0["message"]?.string }
    }

    /// The entries of one list by id. A fix keeps its severity under `issue`, an advisory at
    /// the top.
    private static func entries(
        _ list: NewtonsoftJSON?,
        description: (NewtonsoftJSON) -> String?
    ) -> [String: Entry] {
        var entries: [String: Entry] = [:]
        for json in list?.array ?? [] {
            guard let id = json["id"]?.string, let title = json["title"]?.string else { continue }
            let severity = json["issue"]?["severity"]?.string ?? json["severity"]?.string
            let evidence = json["evidenceUrl"]?.string.flatMap(URL.init(string:))
            entries[id] = Entry(
                title: title,
                description: description(json),
                severity: severity.map(Severity.init),
                targetWorkshopIDs: (json["target"]?["workshopIds"]?.array ?? []).compactMap {
                    $0.integer(as: UInt64.self).map(WorkshopID.init(rawValue:))
                },
                evidence: evidence.flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
            )
        }
        return entries
    }
}
