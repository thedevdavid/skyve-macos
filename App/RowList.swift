import Foundation
import Observation
import SkyveCore

/// A library table's rows with its search, filter, sort order and selection.
///
/// The visible rows are derived when one of those changes, never while drawing.
@Observable
final class RowList<Row: LibraryRow> {
    /// The rows as the scan built them, before ``annotations``.
    private var scanned: [Row] = []
    /// The rows with their authors and severities, less the hidden **Assets** of packages with a
    /// **Mod**, so the counts and bulk actions leave them out too.
    private(set) var rows: [Row] = [] { didSet { refresh() } }
    /// What the rows learn after the scan; set when the **Compatibility report** changes.
    var annotations = RowAnnotations() { didSet { if annotations != oldValue { annotate() } } }
    /// Whether the **Assets** of packages with a **Mod** are left out, as Link Mod Assets does.
    var hidesModPackageAssets = LinkModAssetsSetting.isOn { didSet { if hidesModPackageAssets != oldValue { annotate() } } }
    /// The search box, read as ``LibrarySearch`` reads it. A pasted Workshop link becomes its
    /// **Workshop id**, as in Skyve.
    var searchText = "" {
        didSet {
            if let id = LibrarySearch.workshopID(inLink: searchText), id != searchText { searchText = id }
            refresh()
        }
    }
    var filter = LibraryFilter() { didSet { refresh() } }
    /// What the filters need beyond the rows: the playset the "in playset" filter names, and
    /// whether **Enabled** is kept apart, without which the Enabled filter doesn't apply.
    var filterContext = LibraryFilterContext() { didSet { if filterContext != oldValue { refresh() } } }
    var sortOrder: [KeyPathComparator<Row>] { didSet { refresh() } }
    var selection: Set<Row.ID> = [] { didSet { if selection != oldValue { refreshActions() } } }
    private(set) var visible: [Row] = []
    /// What the Actions menu would do to the selected rows shown, else to every row shown.
    private(set) var actions = BulkActions()
    /// Every author of the rows, by name, then by id for those with none, for the filters.
    private(set) var authors: [WorkshopAuthor] = []

    init(sortOrder: [KeyPathComparator<Row>]) {
        self.sortOrder = sortOrder
    }

    /// Replaces the rows, unless they are the same, so an unchanged reload redraws nothing.
    func show(_ newRows: [Row]) {
        guard newRows != scanned else { return }
        scanned = newRows
        annotate()
    }

    /// The rows shown whose ids are among `ids`, in the table's order. A row the search or
    /// filters hide doesn't count.
    func visibleRows(_ ids: Set<Row.ID>) -> [Row] {
        visible.filter { ids.contains($0.id) }
    }

    /// The selected rows the table shows.
    var selectedRows: [Row] { visibleRows(selection) }

    /// The package of the one selected row, if exactly one is selected.
    var selectedPackageID: Package.ID? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return rows.first { $0.id == id }?.packageID
    }

    private func annotate() {
        rows = scanned
            .filter { !(hidesModPackageAssets && $0.isModPackageAsset) }
            .map { $0.annotated(annotations) }
        let authors = Set(rows.compactMap(\.author)).sorted {
            ($0.name ?? "\u{10FFFF}", $0.userID) < ($1.name ?? "\u{10FFFF}", $1.userID)
        }
        if authors != self.authors { self.authors = authors }
    }

    private func refresh() {
        let search = LibrarySearch(searchText)
        visible = rows
            .filter { filter.matches($0, in: filterContext) && (search.isEmpty || search.matches($0.searchableText)) }
            .sorted(using: sortOrder)
        refreshActions()
    }

    private func refreshActions() {
        let actions = BulkActions(
            visible: visible,
            selected: selectedRows,
            rowCount: rows.count,
            keepingEnabledApart: filterContext.keepsEnabledApart,
            linkingModAssets: hidesModPackageAssets
        )
        if actions != self.actions { self.actions = actions }
    }
}
