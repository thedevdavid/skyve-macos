import SkyveCore

/// What the Mods and Assets toolbar's Actions menu would do: on the selected rows the table
/// shows, else on every row it shows, since a selection hidden by the search or filters doesn't
/// count. ``RowList`` works it out when the rows, the selection or the settings change, never
/// while drawing.
struct BulkActions: Equatable {
    /// The edits that include or exclude rows, and how many rows they change: a mod's edits
    /// carry its package's assets, which the count doesn't add.
    struct IncludedEdits: Equatable {
        var edits: [PlaysetEdit] = []
        var count = 0
    }

    /// The menu's section title, such as "3 Selected" or "All 120".
    var scope = ""
    var include = IncludedEdits()
    var exclude = IncludedEdits()
    /// Whether Enable, Disable and Exclude the Disabled are offered: with **Enabled** kept
    /// apart, for rows with an Enabled flag.
    var offersEnabled = false
    var enable: [PlaysetEdit] = []
    var disable: [PlaysetEdit] = []
    var switchedOff = IncludedEdits()
    /// Each Workshop id once, in the rows' order.
    var workshopIDs: [WorkshopID] = []

    init() {}

    init<Row: LibraryRow>(visible: [Row], selection: Set<Row.ID>, rowCount: Int, keepingEnabledApart: Bool, linkingModAssets: Bool) {
        let selected = visible.filter { selection.contains($0.id) }
        let rows = selected.isEmpty ? visible : selected
        func includedEdits(_ isOn: Bool, of rows: [Row]) -> IncludedEdits {
            let perRow = rows
                .map { $0.includedEdits(isOn, keepingEnabledApart: keepingEnabledApart, linkingModAssets: linkingModAssets) }
                .filter { !$0.isEmpty }
            return IncludedEdits(edits: perRow.flatMap(\.self), count: perRow.count)
        }
        scope = !selected.isEmpty ? "\(rows.count) Selected" : rows.count == rowCount ? "All \(rows.count)" : "\(rows.count) Shown"
        include = includedEdits(true, of: rows.filter { !$0.isIncluded })
        exclude = includedEdits(false, of: rows.filter(\.isIncluded))
        // Kept apart, the stored flag is what an Apply writes. In simple mode the app switches
        // each mod to match its inclusion, and excludes the switched-off ones itself.
        offersEnabled = keepingEnabledApart && rows.contains { $0.enabledFlag != nil }
        if offersEnabled {
            enable = rows.compactMap { $0.enabledFlag == false ? $0.enabledEdit(true) : nil }
            disable = rows.compactMap { $0.enabledFlag == true ? $0.enabledEdit(false) : nil }
            switchedOff = includedEdits(false, of: rows.filter { $0.enabledFlag == false && $0.isIncluded })
        }
        var seen: Set<WorkshopID> = []
        workshopIDs = rows.compactMap(\.workshopID).filter { seen.insert($0).inserted }
    }
}
