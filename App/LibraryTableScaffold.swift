import SkyveCore
import SwiftUI

/// What the Mods and Assets tables share: the search field, the Actions and Filter menus, the
/// empty and loading states, the package menu, Delete and the menu bar's commands on the
/// selection, the edit failures and the package inspector, which opens when a row is chosen.
struct LibraryTableScaffold<Row: LibraryRow, Content: View>: View {
    let title: String
    let model: AppModel
    @Bindable var list: RowList<Row>
    let context: LibraryEditContext
    @ViewBuilder let table: Content
    @State private var isInspectorPresented = false
    @Environment(\.openURL) private var openURL
    /// What the player asked to move to the Trash, until they confirm.
    @State private var trashRequest: TrashRequest?
    /// The toolbar's exclusions, until the player confirms.
    @State private var exclusionRequest: BulkExclusion?
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false
    @AppStorage(LinkModAssetsSetting.key) private var linksModAssets = true
    private var workshop: WorkshopUpdatesModel { .shared(for: model.core) }

    var body: some View {
        confirmations(on: content)
            .libraryEditFailureAlert(context.editing)
            // Authors and severities change with the snapshot and the report, not with the scan.
            .task(id: model.compatibility.report) {
                list.annotations = RowAnnotations(authors: await model.core.workshopAuthors(), report: model.compatibility.report)
            }
            .task(id: linksModAssets) { list.hidesModPackageAssets = linksModAssets }
            .task(id: FilterContextInputs(playsetName: list.filter.playsetName, playsets: model.playsets, library: model.library, keepsApart: keepsApart)) {
                let playset = list.filter.playsetName.flatMap { name in model.playsets?.playset(named: name) }
                list.filterContext = LibraryFilterContext(
                    playset: playset.map { PlaysetMembership($0) },
                    keepsEnabledApart: keepsApart
                )
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .searchable(text: $list.searchText, prompt: "Search \(title.lowercased())")
            .toolbar { toolbar }
            .inspector(isPresented: $isInspectorPresented) { inspector }
            .onChange(of: list.selectedPackageID, initial: true) { _, id in
                if id != nil { isInspectorPresented = true }
            }
            .sectionCommands(commands)
            .onSectionCommand(perform)
    }

    /// The selected rows the table shows.
    private var selectedRows: [Row] {
        list.visible.filter { list.selection.contains($0.id) }
    }

    /// The selected rows' Workshop ids, each once.
    private var selectedWorkshopIDs: [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return selectedRows.compactMap(\.workshopID).filter { seen.insert($0).inserted }
    }

    /// The menu bar commands that act on the selected rows now.
    private var commands: Set<SectionCommand> {
        var commands: Set<SectionCommand> = []
        if let library = model.library, context.writeAccess.isAllowed, !TrashRequest(selectedRows, in: library).targets.isEmpty {
            commands.insert(.moveToTrash)
        }
        let ids = selectedWorkshopIDs
        if !ids.isEmpty { commands.insert(.redownload) }
        if ids.count == 1 { commands.insert(.openWorkshopPage) }
        return commands
    }

    private func perform(_ command: SectionCommand) {
        switch command {
        case .moveToTrash:
            guard let library = model.library, context.writeAccess.isAllowed else { return }
            let request = TrashRequest(selectedRows, in: library)
            if !request.targets.isEmpty { trashRequest = request }
        case .redownload:
            let ids = selectedWorkshopIDs
            if !ids.isEmpty { Task { await workshop.run(WorkshopSteamCommand.redownload(ids)) } }
        case .openWorkshopPage:
            if let id = selectedWorkshopIDs.first, selectedWorkshopIDs.count == 1 { openURL(workshopPageURL(id)) }
        default: break
        }
    }

    private var content: some View {
        Group {
            if model.library == nil {
                ProgressView("Scanning the library…")
            } else if list.rows.isEmpty {
                ContentUnavailableView("No \(title.lowercased())", systemImage: "shippingbox")
            } else if list.visible.isEmpty {
                ContentUnavailableView.search(text: list.searchText)
            } else if let library = model.library {
                table
                    .contextMenu(forSelectionType: Row.ID.self) { ids in
                        if !ids.isEmpty {
                            PackageMenu(
                                rows: list.visible.filter { ids.contains($0.id) },
                                library: library,
                                context: context,
                                workshop: workshop,
                                core: model.core,
                                requestTrash: { trashRequest = $0 }
                            )
                        }
                    }
                    .copyable(Clipboard.payload(list.visible.filter { list.selection.contains($0.id) }.map(\.name)))
                    // Delete asks to move the selected rows to the Trash, as the menu's Move to Trash… does.
                    .onDeleteCommand {
                        let request = TrashRequest(list.visible.filter { list.selection.contains($0.id) }, in: library)
                        if !request.targets.isEmpty, context.writeAccess.isAllowed { trashRequest = request }
                    }
            }
        }
    }

    /// The confirmations of the toolbar's exclusions and of Move to Trash.
    private func confirmations(on content: some View) -> some View {
        content
            .confirmationDialog(
                exclusionRequest?.description ?? "",
                isPresented: Binding(isPresent: $exclusionRequest),
                presenting: exclusionRequest
            ) { request in
                Button("Exclude", role: .destructive) { context.run(request.edits) }
            } message: { _ in
                Text("The current playset is changed and applied, or applied once the game quits.")
            }
            .confirmationDialog(
                trashRequest?.title ?? "",
                isPresented: Binding(isPresent: $trashRequest),
                presenting: trashRequest
            ) { request in
                Button("Move to Trash", role: .destructive) { moveToTrash(request.targets) }
            } message: { request in
                Text(request.message)
            }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            BulkActionsMenu(list: list, context: context) { exclusionRequest = $0 }
                .labelStyle(.titleAndIcon)
            LibraryFilterButton(list: list, playsetNames: model.playsets?.playsets.map(\.name) ?? [], offersEnabled: keepsApart && Row.hasEnabledFlag)
                .labelStyle(.titleAndIcon)
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            // View > Show Inspector (⌃⌘I) toggles it too.
            Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $isInspectorPresented)
                .labelStyle(.titleAndIcon)
                .help("Show or hide the inspector")
        }
    }

    private var inspector: some View {
        Group {
            if let id = list.selectedPackageID, let package = model.library?.package(id) {
                PackageInspector(
                    package: package,
                    compatibility: model.compatibility.items(for: id),
                    playsets: model.playsets?.containing(id),
                    allPlaysets: model.playsets,
                    workshop: workshop,
                    coexistence: model.coexistence
                )
            } else {
                ContentUnavailableView(
                    list.selection.isEmpty ? "No selection" : "\(list.selection.count) selected",
                    systemImage: "sidebar.trailing"
                )
            }
        }
        .inspectorColumnWidth(min: 260, ideal: 300)
        // The queue lives in the Skyve folder, which the preview revision follows.
        .task(id: model.previewRevision) { workshop.reloadQueue() }
    }

    private func moveToTrash(_ targets: [TrashTarget]) {
        let editing = context.editing
        Task {
            do throws(WriteFailure) {
                let outcome = try await model.core.moveToTrash(targets, trash: AppSetup.current.trash)
                if !outcome.failed.isEmpty {
                    editing.failure = outcome.failed.map { "\($0.item.lastPathComponent): \($0.reason)" }.joined(separator: "\n")
                }
            } catch {
                editing.failure = error.message
            }
        }
    }

    private var subtitle: String {
        list.visible.count == list.rows.count
            ? "\(list.rows.count) \(title.lowercased())"
            : "\(list.visible.count) of \(list.rows.count) \(title.lowercased())"
    }
}

/// What the filters' context is computed from.
private struct FilterContextInputs: Equatable {
    let playsetName: String?
    let playsets: Playsets?
    let library: Library?
    let keepsApart: Bool
}

/// A date cell in a library table, as the "Show dates relatively" setting shows dates; empty
/// when there is none.
struct LibraryDateCell: View {
    @Environment(\.shownDate) private var shownDate
    let date: Date?

    var body: some View {
        if let date {
            Text(date, format: shownDate.style).help(date.formatted(date: .long, time: .shortened))
        }
    }
}
