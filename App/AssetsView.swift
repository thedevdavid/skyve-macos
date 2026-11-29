import SkyveCore
import SwiftUI

/// Every installed **Asset**, with search, sorting, filters and an inspector.
struct AssetsView: View {
    let model: AppModel
    @Environment(LibraryTables.self) private var tables
    @State private var editing: PlaysetEditing
    /// The columns' order, widths and which are hidden, kept with the window.
    @SceneStorage("AssetsTableColumns") private var columns = TableColumnCustomization<AssetRow>()

    init(model: AppModel) {
        self.model = model
        _editing = State(initialValue: PlaysetEditing(core: model.core))
    }

    private var context: LibraryEditContext { LibraryEditContext(model: model, editing: editing) }

    var body: some View {
        @Bindable var list = tables.assets
        LibraryTableScaffold(title: "Assets", model: model, list: list, context: context) {
            Table(list.visible, selection: $list.selection, sortOrder: $list.sortOrder, columnCustomization: $columns) {
                namingColumns
                detailColumns
            }
            .onChange(of: list.sortOrder) { LibrarySortSetting.assets.save(list.sortOrder) }
        }
    }

    @TableColumnBuilder<AssetRow, KeyPathComparator<AssetRow>>
    private var namingColumns: some TableColumnContent<AssetRow, KeyPathComparator<AssetRow>> {
        let context = context
        TableColumn("Included", value: \.includedSortKey) { (row: AssetRow) in
            LibraryEditToggle(label: "Include \(row.name)", isOn: row.isIncluded, context: context) {
                row.includedEdits($0, keepingEnabledApart: false, linkingModAssets: false)
            }
        }
        .width(min: 56, ideal: 60)
        .customizationID("included")
        TableColumn("Name", value: \.name, comparator: .localizedStandard) { (row: AssetRow) in
            RowName(name: row.name, isRequired: row.isRequired)
                .foregroundStyle(row.isIncluded ? .primary : .secondary)
        }
        .width(min: 180, ideal: 260)
        .customizationID("name")
        TableColumn("File", value: \.fileName, comparator: .localizedStandard)
            .width(min: 100, ideal: 180)
            .customizationID("file")
        TableColumn("Author", value: \.authorText, comparator: .localizedStandard)
            .width(min: 80, ideal: 120)
            .customizationID("author")
    }

    @TableColumnBuilder<AssetRow, KeyPathComparator<AssetRow>>
    private var detailColumns: some TableColumnContent<AssetRow, KeyPathComparator<AssetRow>> {
        TableColumn("Update Time", value: \.updatedSortKey) { (row: AssetRow) in
            LibraryDateCell(date: row.updated)
        }
        .width(min: 80, ideal: 110)
        .customizationID("updated")
        TableColumn("Date Subscribed", value: \.localTimeSortKey) { (row: AssetRow) in
            LibraryDateCell(date: row.localTime)
        }
        .width(min: 80, ideal: 110)
        .customizationID("subscribed")
        TableColumn("Source", value: \.sourceName, comparator: .localizedStandard)
            .width(min: 70, ideal: 90)
            .customizationID("source")
        TableColumn("Subscription", value: \.subscriptionName, comparator: .localizedStandard)
            .width(min: 80, ideal: 110)
            .customizationID("subscription")
        TableColumn("Package", value: \.packageName, comparator: .localizedStandard)
            .width(min: 100, ideal: 160)
            .customizationID("package")
        TableColumn("Size", value: \.size) { (row: AssetRow) in
            Text(row.size, format: .byteCount(style: .file)).monospacedDigit()
        }
        .width(min: 60, ideal: 80)
        .customizationID("size")
    }
}
