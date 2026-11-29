import Foundation

/// The sort order of a library page, kept across launches as Skyve keeps each page's sorting.
/// `KeyPathComparator` isn't `Codable`, so the column the table sorts by first is stored by
/// name with its direction. A name no column has, or none stored, gives the page's default.
struct LibrarySortSetting<Row> {
    /// The `UserDefaults` key: the column's name, with a leading `-` when it sorts descending.
    let key: String
    /// Each sortable column by name, with the comparator its `TableColumn` makes.
    let columns: [String: KeyPathComparator<Row>]
    let defaultOrder: KeyPathComparator<Row>

    /// The stored sort order, or the default.
    func saved() -> [KeyPathComparator<Row>] {
        guard let stored = UserDefaults.standard.string(forKey: key) else { return [defaultOrder] }
        let isDescending = stored.hasPrefix("-")
        guard var comparator = columns[isDescending ? String(stored.dropFirst()) : stored] else { return [defaultOrder] }
        comparator.order = isDescending ? .reverse : .forward
        return [comparator]
    }

    /// Stores the column the table sorts by first; one no column has stores nothing.
    func save(_ order: [KeyPathComparator<Row>]) {
        guard let first = order.first, let name = columns.first(where: { $0.value.keyPath == first.keyPath })?.key else { return }
        UserDefaults.standard.set(first.order == .reverse ? "-\(name)" : name, forKey: key)
    }
}

extension LibrarySortSetting<ModRow> {
    /// The Mods page, by name unless the player sorted it otherwise. The Enabled column shows
    /// only while **Included** and **Enabled** are kept apart, so it isn't restored otherwise.
    static var mods: Self {
        var columns: [String: KeyPathComparator<ModRow>] = [
            "included": KeyPathComparator(\ModRow.includedSortKey),
            "name": KeyPathComparator(\ModRow.name, comparator: .localizedStandard),
            "version": KeyPathComparator(\ModRow.versionSortKey),
            "author": KeyPathComparator(\ModRow.authorText, comparator: .localizedStandard),
            "updated": KeyPathComparator(\ModRow.updatedSortKey),
            "subscribed": KeyPathComparator(\ModRow.localTimeSortKey),
            "source": KeyPathComparator(\ModRow.sourceName, comparator: .localizedStandard),
            "subscription": KeyPathComparator(\ModRow.subscriptionName, comparator: .localizedStandard),
            "folder": KeyPathComparator(\ModRow.folder, comparator: .localizedStandard),
            "size": KeyPathComparator(\ModRow.size),
        ]
        if IncludedEnabledSetting.isOn {
            columns["enabled"] = KeyPathComparator(\ModRow.enabledSortKey)
        }
        return Self(key: "ModsSortOrder", columns: columns, defaultOrder: columns["name"]!)
    }
}

extension LibrarySortSetting<AssetRow> {
    /// The Assets page, by name unless the player sorted it otherwise.
    static var assets: Self {
        let columns: [String: KeyPathComparator<AssetRow>] = [
            "included": KeyPathComparator(\AssetRow.includedSortKey),
            "name": KeyPathComparator(\AssetRow.name, comparator: .localizedStandard),
            "file": KeyPathComparator(\AssetRow.fileName, comparator: .localizedStandard),
            "author": KeyPathComparator(\AssetRow.authorText, comparator: .localizedStandard),
            "updated": KeyPathComparator(\AssetRow.updatedSortKey),
            "subscribed": KeyPathComparator(\AssetRow.localTimeSortKey),
            "source": KeyPathComparator(\AssetRow.sourceName, comparator: .localizedStandard),
            "subscription": KeyPathComparator(\AssetRow.subscriptionName, comparator: .localizedStandard),
            "package": KeyPathComparator(\AssetRow.packageName, comparator: .localizedStandard),
            "size": KeyPathComparator(\AssetRow.size),
        ]
        return Self(key: "AssetsSortOrder", columns: columns, defaultOrder: columns["name"]!)
    }
}
