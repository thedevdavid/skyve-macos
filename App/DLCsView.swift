import SkyveCore
import SwiftUI

/// The game's DLCs: owned or not, downloaded, included or excluded by `DlcConfig.xml`, and
/// excluded by playsets, with search, an Owned tab and the Steam store's page of each.
///
/// Including or excluding a DLC writes `DlcConfig.xml` and the **Current playset**, so those
/// controls are disabled with the reason in **Read-only mode** and while the game runs. It
/// reads the list when shown, then again whenever the Skyve folder or the library changes. The
/// store data is fetched when the player opens a DLC that has none yet, and on Refresh.
struct DLCsView: View {
    let model: AppModel
    @State private var list: DLCList?
    @State private var sortOrder = [KeyPathComparator(\DLCRow.name, comparator: .localizedStandard)]
    @State private var searchText = ""
    @State private var shown = DLCTab.all
    @State private var selection: DLC.ID?
    @State private var isInspectorPresented = false
    @Environment(\.openURL) private var openURL
    @State private var isWriting = false
    @State private var isRefreshing = false
    /// The DLCs whose store page was asked for in this run, so one with no page isn't asked again.
    /// The rows shown, from ``showRows()``.
    @State private var rows: [DLCRow] = []
    @State private var askedStore: Set<DLC.ID> = []
    @State private var storeFailure: String?
    @State private var writeFailure: String?

    var body: some View {
        Group {
            if let list {
                if list.dlcs.isEmpty {
                    ContentUnavailableView(
                        "No DLCs Known Yet",
                        systemImage: "shippingbox",
                        description: Text("Skyve's DlcConfig.xml lists the DLCs once the game has started with the Companion mod. Refresh asks the Steam store for the game's DLCs.")
                    )
                } else if rows.isEmpty {
                    ContentUnavailableView(
                        shown == .owned && searchText.isEmpty ? "No Owned DLCs Known" : "No Matches",
                        systemImage: "shippingbox",
                        description: Text(shown == .owned && searchText.isEmpty
                            ? "The Companion mod records which DLCs are owned when the game starts."
                            : "No DLC shown here matches the search.")
                    )
                } else {
                    table(list)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("DLCs")
        .navigationSubtitle(list.map(Self.subtitle) ?? "")
        .searchable(text: $searchText, prompt: "Search DLCs")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $shown) {
                    ForEach(DLCTab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Show every DLC, or only those the Companion mod found owned")
            }
            ToolbarItemGroup {
                Menu("Actions", systemImage: "ellipsis") {
                    Button("Include All Shown", systemImage: "checkmark.circle") { setExcluded(rows.map(\.id), false) }
                        .help(writeRefusal ?? "Include the \(rows.count) DLCs shown")
                    Button("Exclude All Shown", systemImage: "xmark.circle") { setExcluded(rows.map(\.id), true) }
                        .help(writeRefusal ?? "Exclude the \(rows.count) DLCs shown")
                }
                .labelStyle(.titleAndIcon)
                .disabled(rows.isEmpty || writeRefusal != nil || isWriting)
                .help(writeRefusal ?? "Include or exclude the \(rows.count) DLCs shown")
                Button("Refresh Store Data", systemImage: "arrow.clockwise") { refreshStore(nil) }
                    .labelStyle(.titleAndIcon)
                    .disabled(isRefreshing)
                    .help("Ask the Steam store for the game's DLCs and each one's description, price and release date")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                // View > Show Inspector (⌃⌘I) toggles it too.
                Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $isInspectorPresented)
                    .labelStyle(.titleAndIcon)
                    .help("Show or hide the inspector")
            }
        }
        .onChange(of: selection, initial: true) { _, id in
            if id != nil { isInspectorPresented = true }
        }
        .sectionCommands(isRefreshing ? [] : [.refresh])
        .onSectionCommand { command in
            if command == .refresh { refreshStore(nil) }
        }
        .inspector(isPresented: $isInspectorPresented) {
            Group {
                if let id = selection, let dlc = list?.dlc(id) {
                    DLCInspector(
                        dlc: dlc,
                        refusal: writeRefusal,
                        isWriting: isWriting,
                        isFetching: isRefreshing,
                        storeFailure: storeFailure,
                        setExcluded: { setExcluded([id], $0) }
                    )
                    .task(id: id) {
                        if dlc.store == nil, !askedStore.contains(id) { refreshStore([id]) }
                    }
                } else {
                    ContentUnavailableView("No selection", systemImage: "sidebar.trailing")
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 320)
        }
        .alert("Couldn't change the DLCs", isPresented: Binding(isPresent: $writeFailure)) {
            Button("OK") {}
        } message: {
            Text(writeFailure ?? "")
        }
        .onChange(of: RowsInput(list: list, searchText: searchText, shown: shown, sortOrder: sortOrder), initial: true) { showRows() }
        .task(id: model.previewRevision) {
            let fresh = await model.core.dlcs()
            if fresh != list { list = fresh }
        }
    }

    private func table(_ list: DLCList) -> some View {
        Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Included") { row in
                Toggle("Include \(row.name)", isOn: Binding { row.isIncluded } set: { setExcluded([row.id], !$0) })
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .disabled(writeRefusal != nil || isWriting)
                    .help(writeRefusal ?? "Whether the game loads it. Changes DlcConfig.xml and the current playset")
            }
            .width(60)
            TableColumn("Name", value: \.name, comparator: .localizedStandard)
                .width(min: 200, ideal: 320)
            TableColumn("Owned", value: \.ownership)
                .width(min: 70, ideal: 90)
            TableColumn("Price", value: \.price)
                .width(min: 60, ideal: 80)
            TableColumn("Downloaded", value: \.downloaded)
                .width(min: 70, ideal: 90)
            TableColumn("Excluded by playsets", value: \.playsets)
                .width(min: 120, ideal: 200)
            TableColumn("App id", value: \.id) { row in
                Text(String(row.id)).monospacedDigit().textSelection(.enabled)
            }
            .width(min: 70, ideal: 90)
        }
        .copyable(Clipboard.payload(selection.flatMap { list.dlc($0) }.map { [$0.displayName] } ?? []))
        .contextMenu(forSelectionType: DLC.ID.self) { ids in
            if let id = ids.first, let dlc = list.dlc(id) {
                Button(dlc.isExcluded ? "Include" : "Exclude", systemImage: dlc.isExcluded ? "checkmark.circle" : "xmark.circle") {
                    setExcluded([id], !dlc.isExcluded)
                }
                .disabled(writeRefusal != nil || isWriting)
                .help(writeRefusal ?? "Whether the game loads it. Changes DlcConfig.xml and the current playset")
                Button("Open Store Page", systemImage: "safari") { openURL(dlc.storePage) }
            }
        }
        .safeAreaBar(edge: .bottom) {
            // The toolbar shows Read-only mode, but not that the game runs.
            let isGameRunning = model.coexistence?.readOnlyReason == nil && model.coexistence?.processes.isGameRunning == true
            let failure = selection == nil ? storeFailure : nil
            if isGameRunning || failure != nil {
                HStack {
                    if isGameRunning {
                        Text("The game is running. Quit it to change which DLCs it loads.")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
                .scenePadding(.minimum)
            }
        }
    }

    /// The rows the table shows, in its order: worked out when the list, the search, the tab or
    /// the order change, not while drawing.
    private func showRows() {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        rows = (list?.dlcs ?? [])
            .filter { shown == .all || $0.ownership == .owned }
            .filter { query.isEmpty || $0.displayName.localizedStandardContains(query) || String($0.id).hasPrefix(query) }
            .map(DLCRow.init)
            .sorted(using: sortOrder)
    }

    private struct RowsInput: Equatable {
        let list: DLCList?
        let searchText: String
        let shown: DLCTab
        let sortOrder: [KeyPathComparator<DLCRow>]
    }

    /// Why including and excluding is off now, or `nil` when it can write.
    private var writeRefusal: String? {
        guard let coexistence = model.coexistence else { return "Read-only mode: checking whether Skyve.exe is running" }
        if let reason = coexistence.readOnlyReason { return "Read-only mode: \(reason.message)" }
        if coexistence.processes.isGameRunning { return "The game is running. Quit it to change which DLCs it loads" }
        return nil
    }

    private func setExcluded(_ ids: [DLC.ID], _ excluded: Bool) {
        isWriting = true
        Task {
            do throws(WriteFailure) {
                try await model.core.setDLCsExcluded(ids, excluded)
            } catch {
                writeFailure = error.message
            }
            list = await model.core.dlcs()
            isWriting = false
        }
    }

    /// Asks the store about `ids`, or with `nil` about the game's DLCs and every DLC listed.
    private func refreshStore(_ ids: [DLC.ID]?) {
        guard !isRefreshing else { return }
        isRefreshing = true
        askedStore.formUnion(ids ?? list?.dlcs.map(\.id) ?? [])
        Task {
            do {
                list = try await model.core.refreshDLCStoreDetails(ids, using: AppSetup.current.steamClient)
                storeFailure = nil
            } catch {
                storeFailure = "Couldn't reach the Steam store: \(error.localizedDescription)"
            }
            isRefreshing = false
        }
    }

    private static func subtitle(_ list: DLCList) -> String {
        let owned = list.dlcs.filter { $0.ownership == .owned }.count
        let excluded = list.dlcs.filter(\.isExcluded).count
        return "\(list.dlcs.count) DLCs, \(owned) owned, \(excluded) excluded"
    }
}

private enum DLCTab: CaseIterable {
    case all, owned

    var title: String {
        switch self {
        case .all: "All"
        case .owned: "Owned"
        }
    }
}

nonisolated private struct DLCRow: Identifiable {
    let id: UInt32
    let name: String
    let isIncluded: Bool
    let ownership: String
    let price: String
    let downloaded: String
    let playsets: String

    init(_ dlc: DLC) {
        id = dlc.id
        name = dlc.displayName
        isIncluded = !dlc.isExcluded
        ownership = dlc.ownership.title
        price = dlc.store.map { $0.isFree ? "Free" : $0.price ?? "" } ?? ""
        downloaded = dlc.isDownloaded ? "Yes" : ""
        playsets = dlc.excludingPlaysets.formatted(.list(type: .and))
    }
}

nonisolated private extension DLCOwnership {
    var title: String {
        switch self {
        case .owned: "Owned"
        case .notOwned: "Not owned"
        case .unknown: "Unknown"
        }
    }
}

/// One DLC: whether the game loads it, and what the Steam store says about it.
private struct DLCInspector: View {
    let dlc: DLC
    let refusal: String?
    let isWriting: Bool
    let isFetching: Bool
    let storeFailure: String?
    let setExcluded: (Bool) -> Void

    var body: some View {
        Form {
            Section {
                Text(dlc.displayName).font(.headline).textSelection(.enabled)
                Toggle("Included", isOn: Binding { !dlc.isExcluded } set: { setExcluded(!$0) })
                    .disabled(refusal != nil || isWriting)
                    .help(refusal ?? "Whether the game loads it. Changes DlcConfig.xml and the current playset")
                LabeledContent("Owned", value: dlc.ownership.title)
                if !dlc.excludingPlaysets.isEmpty {
                    LabeledContent("Excluded by", value: dlc.excludingPlaysets.formatted(.list(type: .and)))
                }
                LabeledContent("App id") { Text(String(dlc.id)).monospacedDigit().textSelection(.enabled) }
            }
            Section("Steam store") {
                if let store = dlc.store {
                    if let summary = store.summary {
                        Text(summary).textSelection(.enabled)
                    }
                    LabeledContent("Price", value: store.isFree ? "Free" : store.price ?? "Not shown")
                    if let before = store.priceBeforeDiscount {
                        LabeledContent("Before discount", value: before)
                    }
                    if let date = store.releaseDate {
                        LabeledContent("Released", value: date.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: .gmt)))
                    } else if let expected = store.expectedRelease {
                        LabeledContent("Release", value: expected)
                    }
                } else if isFetching {
                    ProgressView("Asking the Steam store…")
                } else if let storeFailure {
                    Label(storeFailure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Text("The Steam store has no data for this DLC.").foregroundStyle(.secondary)
                }
                Link("Open Store Page", destination: dlc.storePage)
            }
        }
        .formStyle(.grouped)
    }
}
