import Foundation

/// Another player's **Compatibility report**, read from the `CompatibilityReport.json` that
/// Skyve writes into its log zip as `Skyve\CompatibilityReport.json`, or that this app writes
/// into its own log bundle as `Skyve/CompatibilityReport.json`. It is only shown: it has no
/// actions and no snoozes, and nothing is written for it.
public struct ImportedCompatibilityReport: Sendable, Equatable {
    /// The name of the file it was read from, a `.json` or a log zip.
    public var fileName: String
    /// Every package the report lists, each with the items that have a severity.
    public var packages: [ImportedReportPackage]

    /// The items to show, as this app's own report lists them: those of a package with
    /// something above Info. Most severe first, then by package name.
    public var listedItems: [ImportedReportItem] {
        packages.filter { ($0.severity ?? .info) > .info }
            .flatMap(\.items)
            .sorted { ($1.severity, $0.packageName.localizedLowercase, $0.id) < ($0.severity, $1.packageName.localizedLowercase, $1.id) }
    }
}

/// One package in another player's report, as their Skyve described it.
public struct ImportedReportPackage: Sendable, Equatable, Identifiable {
    /// Its position in the report.
    public var id: Int
    /// Its **Workshop id**, `nil` for a local package.
    public var workshopID: WorkshopID?
    public var name: String
    /// Whether it is a mod; `false` too for a package from this app's own log bundle, which
    /// doesn't say.
    public var isMod: Bool
    public var items: [ImportedReportItem]

    /// The most severe of its items.
    public var severity: CompatibilitySeverity? { items.map(\.severity).max() }
}

/// One problem in another player's report.
public struct ImportedReportItem: Sendable, Hashable, Identifiable {
    /// The package's position in the report, then the item's.
    public var id: String
    public var packageName: String
    public var category: CompatibilityCategory
    public var severity: CompatibilitySeverity
    /// What is wrong, in a sentence.
    public var message: String
    /// The catalogue's note, when it has one.
    public var note: String?
    /// The Workshop items it names, by name where this app knows them.
    public var related: [NamedWorkshopItem]
    /// What their Skyve suggested, shown and never run.
    public var suggestion: String?
}

/// A Workshop item another player's report names.
public struct NamedWorkshopItem: Sendable, Hashable {
    public var id: WorkshopID
    public var name: String?

    public var displayName: String { name ?? "Workshop item \(id)" }
}

public enum ReportImportFailure: Error, Equatable, CustomStringConvertible {
    /// The file, or the zip entry, couldn't be read.
    case unreadable(String)
    /// The log zip holds no `Skyve/CompatibilityReport.json`.
    case noReportInZip
    /// The JSON is neither Skyve's compatibility report nor this app's own.
    case notAReport(String)

    public var description: String {
        switch self {
        case .unreadable(let message): "The report couldn't be read: \(message)."
        case .noReportInZip: "The zip file has no Skyve/CompatibilityReport.json. Skyve adds one to every log zip it saves."
        case .notAReport(let message): "The file isn't a Skyve compatibility report: \(message)."
        }
    }
}

extension Core {
    /// The file extensions an import of another player's report reads.
    public static let importableReportExtensions = ["json", "zip"]

    /// Reads another player's **Compatibility report** from a `CompatibilityReport.json`, or
    /// from one of Skyve's log zips that holds one. The file is read into memory and nothing is
    /// written, so this works in **Read-only mode** too. Related items are named from the
    /// report itself, then from the imported **Compatibility snapshot** and Steam's item details.
    ///
    /// As in Skyve, a `.zip` is read as a log zip, looking for `Skyve\CompatibilityReport.json`
    /// and then `Skyve/CompatibilityReport.json`. Skyve extracts that entry to its temporary
    /// folder first; here it is read in memory. Besides Skyve's list of packages, the JSON may be
    /// the one object this app's own log bundle holds (``BundledCompatibilityReport``).
    public func importedCompatibilityReport(from file: URL) throws(ReportImportFailure) -> ImportedCompatibilityReport {
        let contents: Data
        do {
            contents = try Data(contentsOf: file, options: .mappedIfSafe)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        var bytes = contents
        if file.pathExtension.lowercased() == "zip" {
            let entry: Data?
            do throws(ZipEntryReader.Failure) {
                entry = try ZipEntryReader(contents).contents(ofFirst: [#"Skyve\CompatibilityReport.json"#, "Skyve/CompatibilityReport.json"])
            } catch {
                throw .unreadable(error.description)
            }
            guard let entry else { throw .noReportInZip }
            bytes = entry
        }
        let decoded: [Lenient<ReportFile.Entry>]
        do {
            decoded = try JSONDecoder().decode([Lenient<ReportFile.Entry>].self, from: bytes)
        } catch {
            // This app's own log bundle holds its report as one object, not Skyve's list.
            if case DecodingError.typeMismatch = error, let bundled = try? BundledCompatibilityReport.decode(bytes) {
                var names = ReportNames(entries: [])
                names.add(bundled.items.flatMap { item in item.related.compactMap { related in related.name.map { (WorkshopID(rawValue: related.workshopID), $0) } } })
                names.add(otherNames())
                return ImportedCompatibilityReport(fileName: file.lastPathComponent, packages: BundledReportFile.packages(bundled, names: names))
            }
            throw .notAReport(Self.reason(error))
        }
        // A damaged entry is left out, but a list with no package in it isn't a report.
        let entries = decoded.compactMap(\.value)
        guard !entries.isEmpty || decoded.isEmpty else { throw .notAReport("it lists no packages") }

        var names = ReportNames(entries: entries)
        names.add(otherNames())

        let packages = entries.enumerated().map { index, entry in
            ReportFile.package(entry, at: index, names: names)
        }
        return ImportedCompatibilityReport(fileName: file.lastPathComponent, packages: packages)
    }

    /// The names of Workshop items that the imported **Compatibility snapshot** and Steam's item
    /// details give, for related items a report doesn't name.
    private func otherNames() -> [(WorkshopID, String)] {
        let store = CompatibilityStore(storage: roots.appStorage)
        return (store.snapshotData()?.catalogue.packages.map { ($0.id, $0.name) } ?? [])
            + (SteamDetailsStore(storage: roots.appStorage).read()?.files.compactMap { file in file.title.map { (file.id, $0) } } ?? [])
    }

    private static func reason(_ error: any Error) -> String {
        if case DecodingError.typeMismatch = error { "it isn't a list of packages" } else { "it isn't valid JSON" }
    }
}

/// The names of Workshop items, the first source that names one winning.
private struct ReportNames {
    private var names: [WorkshopID: String] = [:]

    init(entries: [ReportFile.Entry]) {
        for entry in entries {
            if let package = entry.package, let id = package.workshopID, let name = package.name { names[id] = names[id] ?? name }
            for item in entry.items {
                if let id = item.packageID.flatMap(ReportFile.workshopID), let name = item.packageName { names[id] = names[id] ?? name }
            }
        }
    }

    mutating func add(_ pairs: [(WorkshopID, String)]) {
        for (id, name) in pairs where !name.isEmpty { names[id] = names[id] ?? name }
    }

    func name(of id: WorkshopID) -> String? { names[id] }
}

/// This app's own `Skyve/CompatibilityReport.json`, as ``BundledCompatibilityReport`` writes it.
/// Its items already hold their sentence and severity, so they are read as written, grouped into
/// packages in the order they come.
private enum BundledReportFile {
    static func packages(_ report: BundledCompatibilityReport, names: ReportNames) -> [ImportedReportPackage] {
        var packages: [ImportedReportPackage] = []
        var positions: [String: Int] = [:]
        for item in report.items {
            // An item whose severity this app doesn't know is left out, as a damaged entry is.
            guard let severity = CompatibilitySeverity.allCases.first(where: { $0.description == item.severity }) else { continue }
            let workshopID = item.workshopID.flatMap(ReportFile.workshopID)
            let key = workshopID.map { "workshop \($0)" } ?? item.localPath.map { "local \($0)" } ?? "name \(item.packageName)"
            let position: Int
            if let known = positions[key] {
                position = known
            } else {
                position = packages.count
                positions[key] = position
                packages.append(ImportedReportPackage(id: position, workshopID: workshopID, name: item.packageName, isMod: false, items: []))
            }
            packages[position].items.append(ImportedReportItem(
                id: "\(position)-\(packages[position].items.count)",
                packageName: packages[position].name,
                category: CompatibilityCategory(rawValue: item.category) ?? .info,
                severity: severity,
                message: item.message,
                note: item.note,
                related: item.related.compactMap { ReportFile.workshopID($0.workshopID) }.map { NamedWorkshopItem(id: $0, name: names.name(of: $0)) },
                suggestion: item.action
            ))
        }
        return packages
    }
}

/// Skyve's `CompatibilityReport.json`, as its `LogUtil.AddCompatibilityReport` writes it with
/// Newtonsoft.Json: an indented list of its `CompatibilityInfo`, one per package that is included,
/// or that isn't and has an item at its Warning level (50) or above. Enums are numbers. Neither
/// the message nor the level of an item is written; Skyve works both out again on import, from
/// the status's type and action, and so does this reader.
private enum ReportFile {
    struct Entry: Decodable {
        var package: Package?
        var items: [Item]

        enum CodingKeys: String, CodingKey { case package = "DtoPackage", items = "ReportItems" }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            package = (try? container.decodeIfPresent(Lenient<Package>.self, forKey: .package))?.value
            items = ((try? container.decodeIfPresent([Lenient<Item>].self, forKey: .items)) ?? []).compactMap(\.value)
        }
    }

    /// `CompatibilityInfo.DtoLocalPackage`. `LocalSize`, `LocalTime`, `Folder`, `FilePath` and
    /// `IsBuiltIn` describe the other player's install and aren't read.
    struct Package: Decodable {
        var id: UInt64?
        var name: String?
        var isMod: Bool
        var isLocal: Bool

        var workshopID: WorkshopID? { isLocal ? nil : id.flatMap(ReportFile.workshopID) }

        enum CodingKeys: String, CodingKey { case id = "Id", name = "Name", isMod = "IsMod", isLocal = "IsLocal" }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decodeIfPresent(UInt64.self, forKey: .id)
            name = try? container.decodeIfPresent(String.self, forKey: .name)
            isMod = (try? container.decodeIfPresent(Bool.self, forKey: .isMod)) ?? false
            isLocal = (try? container.decodeIfPresent(Bool.self, forKey: .isLocal)) ?? false
        }
    }

    /// `ReportItem`. `LocaleKey` and `LocaleParams` name a sentence in Skyve's translations,
    /// which this app doesn't have, so the sentence comes from the status instead.
    struct Item: Decodable {
        var packageID: UInt64?
        var packageName: String?
        /// `ReportType`.
        var reportType: Int?
        var packages: [UInt64]
        var status: Status?

        enum CodingKeys: String, CodingKey {
            case packageID = "PackageId", packageName = "PackageName", reportType = "Type", packages = "Packages", status = "StatusDTO"
        }

        private struct PseudoPackage: Decodable {
            var id: UInt64
            enum CodingKeys: String, CodingKey { case id = "Id" }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            packageID = try? container.decodeIfPresent(UInt64.self, forKey: .packageID)
            packageName = try? container.decodeIfPresent(String.self, forKey: .packageName)
            reportType = try? container.decodeIfPresent(Int.self, forKey: .reportType)
            packages = ((try? container.decodeIfPresent([Lenient<PseudoPackage>].self, forKey: .packages)) ?? []).compactMap(\.value?.id)
            status = (try? container.decodeIfPresent(Lenient<Status>.self, forKey: .status))?.value
        }
    }

    /// `GenericPackageStatus`: `Type` is the name of the status's class, and `IntType` its
    /// `StatusType`, `InteractionType` or `PackageStability`.
    struct Status: Decodable {
        var kind: String
        var type: Int
        var action: Int
        var packages: [UInt64]
        var note: String?

        enum CodingKeys: String, CodingKey { case kind = "Type", type = "IntType", action = "Action", packages = "Packages", note = "Note" }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let kind = (try? container.decodeIfPresent(String.self, forKey: .kind)) ?? ""
            // As Skyve's `ToGenericPackage`, a full type name counts by its last part.
            self.kind = kind.split(separator: ".").last.map(String.init) ?? kind
            type = (try? container.decodeIfPresent(Int.self, forKey: .type)) ?? 0
            action = (try? container.decodeIfPresent(Int.self, forKey: .action)) ?? 0
            packages = (try? container.decodeIfPresent([UInt64].self, forKey: .packages)) ?? []
            let note = (try? container.decodeIfPresent(String.self, forKey: .note)) ?? nil
            self.note = note?.isEmpty == false ? note : nil
        }
    }

    static func workshopID(_ raw: UInt64) -> WorkshopID? { raw == 0 ? nil : WorkshopID(rawValue: raw) }

    static func package(_ entry: Entry, at index: Int, names: ReportNames) -> ImportedReportPackage {
        let itemWorkshopID: WorkshopID? = entry.items.lazy.compactMap { $0.packageID.flatMap(workshopID) }.first
        let workshopID: WorkshopID? = entry.package?.workshopID ?? itemWorkshopID
        let candidates: [String?] = [entry.package?.name, entry.items.lazy.compactMap(\.packageName).first, workshopID.flatMap(names.name(of:))]
        let givenName: String? = candidates.lazy.compactMap(\.self).first { !$0.isEmpty }
        let fallbackName: String = workshopID.map { "Workshop item \($0)" } ?? "Package \(index + 1)"
        let name: String = givenName ?? fallbackName
        let items: [ImportedReportItem] = entry.items.enumerated().compactMap { itemIndex, item in
            reportItem(item, id: "\(index)-\(itemIndex)", packageName: name, names: names)
        }
        return ImportedReportPackage(id: index, workshopID: workshopID, name: name, isMod: entry.package?.isMod ?? false, items: items)
    }

    /// The item at the level Skyve gives its status, or `nil` for one at level 0, which
    /// reports nothing.
    private static func reportItem(_ item: Item, id: String, packageName: String, names: ReportNames) -> ImportedReportItem? {
        guard let status = item.status, let severity = CompatibilitySeverity(notification: notification(of: status)) else { return nil }
        // The item's own packages are those the sentence names; the status's are a fallback.
        let ids = (item.packages.isEmpty ? status.packages : item.packages).compactMap(workshopID)
        return ImportedReportItem(
            id: id,
            packageName: packageName,
            category: category(item.reportType),
            severity: severity,
            message: message(of: status),
            note: status.note,
            related: ids.map { NamedWorkshopItem(id: $0, name: names.name(of: $0)) },
            suggestion: suggestion(status.action)
        )
    }

    // MARK: Skyve's levels and wording

    /// The level Skyve's `Notification` gives a status, from the `CRN` attributes on its enums:
    /// a stability's level, or the higher of the status or interaction type's and the action's.
    /// Optional packages are at their own level (0), as Skyve has them unless the player
    /// treats optional items as required, which the report doesn't say.
    static func notification(of status: Status) -> Int {
        switch status.kind {
        case "StabilityStatus": stabilityLevels[status.type] ?? 0
        case "PackageStatus": max(statusLevels[status.type] ?? 0, actionLevels[status.action] ?? 0)
        case "PackageInteraction": max(interactionLevels[status.type] ?? 0, actionLevels[status.action] ?? 0)
        default: 0
        }
    }

    private static let stabilityLevels: [Int: Int] = [
        Stability.notReviewed: 10, Stability.stable: 0, 2: 10, 3: 50, Stability.broken: 80, Stability.brokenFromPatch: 70,
        6: 0, 7: 0, 8: 50, 96: 30, Stability.local: 30, Stability.assetNotReviewed: 10, 99: 80,
    ]

    private static let statusLevels: [Int: Int] = [
        StatusType.deprecated: 30, StatusType.reupload: 50, StatusType.causesIssues: 50, StatusType.savesCantLoadWithoutIt: 50,
        StatusType.testVersion: 10, StatusType.sourceCodeNotAvailable: 50, StatusType.musicCanBeCopyrighted: 30,
        StatusType.incompleteDescription: 30, 1000: 40, 1001: 80, StatusType.autoDeprecated: 10,
    ]

    private static let interactionLevels: [Int: Int] = [
        InteractionType.successor: 90, InteractionType.sameFunctionality: 30, InteractionType.incompatibleWith: 60,
        InteractionType.requirementAlternative: 10, InteractionType.causesIssuesWith: 30, InteractionType.requiredPackages: 40,
        9999: 20, 1000: 10, 1001: 60,
    ]

    private static let actionLevels: [Int: Int] = [
        Action.requiresConfiguration: 60, Action.unsubscribeThis: 80, Action.unsubscribeOther: 80, Action.switchTo: 90,
        Action.excludeThis: 60, Action.excludeOther: 60, Action.includeThis: 20, Action.includeOther: 10,
    ]

    private static func category(_ reportType: Int?) -> CompatibilityCategory {
        switch reportType {
        case 0: .stability
        case 1: .successors
        case 2, optionalPackagesReportType: .requiredPackages
        case 4: .missingDLC
        case 5: .compatibility
        case 6: .alternatives
        case 7: .status
        case 8: .ambiguous
        case 9: .requiredItem
        default: .info
        }
    }

    private static func message(of status: Status) -> String {
        switch (status.kind, status.type) {
        case ("StabilityStatus", 96): "Its author has retired, so it may get no more fixes."
        case ("StabilityStatus", Stability.local): "It is a local copy of a Workshop item."
        case ("StabilityStatus", 99): "Steam marks it incompatible."
        case ("StabilityStatus", let stability): Stability.describe(stability)?.message ?? "Skyve's catalogue rates how stable it is."
        case ("PackageStatus", StatusType.deprecated): "It is deprecated."
        case ("PackageStatus", StatusType.reupload): "It is a re-upload of another item."
        case ("PackageStatus", StatusType.causesIssues): "It causes issues."
        case ("PackageStatus", StatusType.savesCantLoadWithoutIt): "Saves that use it can't load without it."
        case ("PackageStatus", StatusType.testVersion): "It is a test version."
        case ("PackageStatus", StatusType.sourceCodeNotAvailable): "Its source code isn't available."
        case ("PackageStatus", StatusType.musicCanBeCopyrighted): "Its music may be copyrighted, so streams and videos may be flagged."
        case ("PackageStatus", StatusType.incompleteDescription): "Its description is incomplete."
        case ("PackageStatus", 1000): "It needs DLC that the player doesn't have."
        case ("PackageStatus", 1001): "It is succeeded by another item in use."
        case ("PackageStatus", StatusType.autoDeprecated): "It hasn't been updated since the game's last update in June 2023."
        case ("PackageInteraction", InteractionType.successor): "It is succeeded by another item."
        case ("PackageInteraction", InteractionType.sameFunctionality): "It does the same as another item in use."
        case ("PackageInteraction", InteractionType.incompatibleWith): "It is incompatible with another item in use."
        case ("PackageInteraction", InteractionType.requirementAlternative): "Another item can stand in for one it needs."
        case ("PackageInteraction", InteractionType.causesIssuesWith): "It causes issues with another item in use."
        case ("PackageInteraction", InteractionType.requiredPackages): "It needs items that aren't in use."
        case ("PackageInteraction", 9999): "Items in use need it."
        case ("PackageInteraction", 1000): "It succeeds another item."
        case ("PackageInteraction", 1001): "It is identical to another item in use."
        default: "Skyve's catalogue flags it."
        }
    }

    private static func suggestion(_ action: Int) -> String? {
        switch action {
        case Action.subscribeToPackages: "Subscribe to the items named"
        case Action.requiresConfiguration: "Check its settings"
        case Action.selectOne: "Keep only one"
        case Action.unsubscribeThis: "Unsubscribe"
        case Action.unsubscribeOther: "Unsubscribe from the others"
        case Action.switchTo: "Use the successor"
        case Action.excludeThis: "Exclude"
        case Action.excludeOther: "Exclude the others"
        case Action.includeThis: "Include"
        case Action.includeOther: "Include the others"
        default: nil
        }
    }
}

/// A value that decodes as `nil` where its JSON doesn't fit, so one damaged entry of a list
/// doesn't spoil the rest.
private struct Lenient<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}
