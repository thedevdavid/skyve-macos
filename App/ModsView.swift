import SkyveCore
import SwiftUI

/// Every installed **Mod**, with search, sorting, filters and an inspector, or their
/// **Load order**.
struct ModsView: View {
    let model: AppModel
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        Group {
            if router.showsLoadOrder {
                LoadOrderView(model: model)
            } else {
                ModsTable(model: model)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $router.showsLoadOrder) {
                    Text("Mods").tag(false)
                    Text("Load Order").tag(true)
                }
                .pickerStyle(.segmented)
                .help("Show the mods, or the order the game loads them in")
            }
        }
    }
}

private struct ModsTable: View {
    let model: AppModel
    @Environment(LibraryTables.self) private var tables
    @State private var editing: PlaysetEditing
    /// Whether **Included** and **Enabled** stay apart; otherwise there is no Enabled column.
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false
    @AppStorage(LinkModAssetsSetting.key) private var linksModAssets = true
    /// The columns' order, widths and which are hidden, kept with the window.
    @SceneStorage("ModsTableColumns") private var columns = TableColumnCustomization<ModRow>()

    init(model: AppModel) {
        self.model = model
        _editing = State(initialValue: PlaysetEditing(core: model.core))
    }

    private var context: LibraryEditContext { LibraryEditContext(model: model, editing: editing) }

    var body: some View {
        @Bindable var list = tables.mods
        LibraryTableScaffold(title: "Mods", model: model, list: list, context: context) {
            Table(list.visible, selection: $list.selection, sortOrder: $list.sortOrder, columnCustomization: $columns) {
                namingColumns
                detailColumns
            }
            .onChange(of: list.sortOrder) { LibrarySortSetting.mods.save(list.sortOrder) }
            .onChange(of: keepsApart) {
                if !keepsApart, list.sortOrder.first?.keyPath == \ModRow.enabledSortKey {
                    list.sortOrder = LibrarySortSetting.mods.saved()
                }
            }
        }
    }

    @TableColumnBuilder<ModRow, KeyPathComparator<ModRow>>
    private var namingColumns: some TableColumnContent<ModRow, KeyPathComparator<ModRow>> {
        let context = context
        let keepsApart = keepsApart
        TableColumn("Included", value: \.includedSortKey) { (row: ModRow) in
            LibraryEditToggle(label: "Include \(row.name)", isOn: row.isIncluded, isLocked: row.isRequired, context: context) {
                row.includedEdits($0, keepingEnabledApart: keepsApart, linkingModAssets: linksModAssets)
            }
        }
        .width(min: 56, ideal: 60)
        .customizationID("included")
        if keepsApart {
            TableColumn("Enabled", value: \.enabledSortKey) { (row: ModRow) in
                LibraryEditToggle(label: "Enable \(row.name)", isOn: row.isEnabled, isLocked: row.isRequired, context: context) {
                    row.enabledEdit($0).map { [$0] } ?? []
                }
                    .disabled(!row.isIncluded)
            }
            .width(min: 56, ideal: 60)
            .customizationID("enabled")
        }
        TableColumn("Name", value: \.name, comparator: .localizedStandard) { (row: ModRow) in
            RowName(name: row.name, isRequired: row.isRequired)
                .foregroundStyle(row.isIncluded ? .primary : .secondary)
        }
        .width(min: 180, ideal: 260)
        .customizationID("name")
        TableColumn("Compatibility") { (row: ModRow) in
            CompatibilityBadge(severity: model.compatibility.severity(for: row.packageID))
        }
        .width(min: 30, ideal: 40)
        .customizationID("compatibility")
        TableColumn("Version", value: \.versionSortKey) { (row: ModRow) in
            Text(row.versionText).monospacedDigit()
        }
        .width(min: 60, ideal: 90)
        .customizationID("version")
        TableColumn("Author", value: \.authorText, comparator: .localizedStandard)
            .width(min: 80, ideal: 120)
            .customizationID("author")
    }

    @TableColumnBuilder<ModRow, KeyPathComparator<ModRow>>
    private var detailColumns: some TableColumnContent<ModRow, KeyPathComparator<ModRow>> {
        TableColumn("Update Time", value: \.updatedSortKey) { (row: ModRow) in
            LibraryDateCell(date: row.updated)
        }
        .width(min: 80, ideal: 110)
        .customizationID("updated")
        TableColumn("Date Subscribed", value: \.localTimeSortKey) { (row: ModRow) in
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
        TableColumn("Folder", value: \.folder, comparator: .localizedStandard)
            .width(min: 80, ideal: 140)
            .customizationID("folder")
        TableColumn("Size", value: \.size) { (row: ModRow) in
            Text(row.size, format: .byteCount(style: .file)).monospacedDigit()
        }
        .width(min: 60, ideal: 80)
        .customizationID("size")
    }
}
