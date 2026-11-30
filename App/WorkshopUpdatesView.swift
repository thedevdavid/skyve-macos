import SkyveCore
import SwiftUI

/// The Workshop packages that need Steam's attention, in one table with a section each: the
/// **Out of date** packages, the subscribed items not downloaded, and the **Subscription queue**.
/// A row's context menu and the Workshop menu act on the selection: Download Again, Open
/// Workshop Page and Unsubscribe for out-of-date rows, Take Out of Queue for queued ones. The
/// toolbar downloads every item of a section, opens Subscribe by Workshop ID, and refreshes
/// Steam's item details, which the subtitle dates. Problems show in a status bar below.
struct WorkshopUpdatesView: View {
    let model: AppModel
    @State private var workshop: WorkshopUpdatesModel
    @State private var selection: Set<WorkshopRow.ID> = []
    @State private var isSubscribingByID = false
    @Environment(\.shownDate) private var shownDate
    @Environment(\.openURL) private var openURL

    init(model: AppModel) {
        self.model = model
        _workshop = State(initialValue: .shared(for: model.core))
    }

    var body: some View {
        Group {
            if let updates = workshop.updates {
                let rows = WorkshopRows(updates: updates, queue: workshop.queue ?? updates.queue, model: model, workshop: workshop, dateStyle: shownDate.style)
                if rows.isEmpty, (workshop.queue ?? updates.queue).problem == nil {
                    ContentUnavailableView(
                        "Every Workshop Package Is Up to Date",
                        systemImage: "checkmark.circle",
                        description: Text("Nothing is out of date, waiting for a download, or queued.")
                    )
                } else {
                    table(rows)
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Workshop updates")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .safeAreaBar(edge: .bottom) { statusBar }
        .sheet(isPresented: $isSubscribingByID) {
            SubscribeByWorkshopIDSheet(core: model.core, revision: model.previewRevision, library: model.library, workshop: workshop, coexistence: model.coexistence)
        }
        .sectionCommands(commands)
        .onSectionCommand(perform)
        // The library follows Steam's Workshop record and folder; the preview revision follows
        // the Skyve folder, where the Subscription queue lives.
        .task(id: ReloadKey(library: model.library, revision: model.previewRevision)) {
            await workshop.reload()
        }
    }

    private func table(_ rows: WorkshopRows) -> some View {
        Table(of: WorkshopRow.self, selection: $selection) {
            TableColumn("Name", value: \.name)
                .width(min: 160, ideal: 260)
            TableColumn("Status") { row in
                Text(row.status)
                    .foregroundStyle(.secondary)
                    .help(row.statusHelp)
            }
            .width(min: 200, ideal: 380)
            TableColumn("Workshop id") { row in
                Text(row.workshopID.description).monospacedDigit().textSelection(.enabled)
            }
            .width(min: 90, ideal: 110)
        } rows: {
            if !rows.outOfDate.isEmpty {
                Section("Out of Date (\(rows.outOfDate.count))") {
                    ForEach(rows.outOfDate) { TableRow($0) }
                }
            }
            if !rows.notDownloaded.isEmpty {
                Section("Subscribed but Not Downloaded (\(rows.notDownloaded.count))") {
                    ForEach(rows.notDownloaded) { TableRow($0) }
                }
            }
            if !rows.queued.isEmpty {
                Section("Subscription Queue (\(rows.queued.count))") {
                    ForEach(rows.queued) { TableRow($0) }
                }
            }
        }
        .contextMenu(forSelectionType: WorkshopRow.ID.self) { ids in
            if !ids.isEmpty {
                RowActions(rows: rows.all.filter { ids.contains($0.id) }, workshop: workshop, coexistence: model.coexistence)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if let updates = workshop.updates {
            let redownloadable = updates.outOfDate.filter(\.canRedownload).map(\.id)
            ToolbarItemGroup {
                Menu("Download", systemImage: "arrow.down") {
                    Button("Download Every Out-of-Date Package Again") {
                        Task { await workshop.run(WorkshopSteamCommand.redownload(redownloadable)) }
                    }
                    .disabled(redownloadable.isEmpty)
                    Button("Download Every Item Not Downloaded") {
                        Task { await workshop.run(WorkshopSteamCommand.redownload(updates.notDownloaded)) }
                    }
                    .disabled(updates.notDownloaded.isEmpty)
                }
                .labelStyle(.titleAndIcon)
                .help("Ask Steam to download every out-of-date package again, except those gone from the Workshop, or every subscribed item not in the Workshop folder")
                Button("Subscribe by Workshop ID…", systemImage: "plus") { isSubscribingByID = true }
                    .labelStyle(.titleAndIcon)
                    .help("Subscribe to, or unsubscribe from, Workshop items by their ids or links")
            }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { await workshop.refresh() }
            }
            .labelStyle(.titleAndIcon)
            .disabled(workshop.isRefreshing)
            .help("Ask Steam for the latest details of the installed Workshop packages")
        }
    }

    /// When Steam's item details were last checked.
    private var subtitle: String {
        if workshop.isRefreshing { return "Asking Steam…" }
        guard let checkedAt = workshop.updates?.serverCheckedAt else { return "Steam's item details not checked yet" }
        return "Steam's item details checked \(checkedAt.formatted(shownDate.style))"
    }

    /// What went wrong, and what Steam waits on, as a window's status bar shows it.
    @ViewBuilder
    private var statusBar: some View {
        let notes = statusNotes
        if !notes.isEmpty {
            VStack(alignment: .leading) {
                ForEach(notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle")
                }
            }
            .font(.callout)
            .foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scenePadding(.minimum)
        }
    }

    private var statusNotes: [String] {
        var notes: [String] = []
        if let error = workshop.refreshError { notes.append("Steam could not be reached: \(error)") }
        if workshop.updates?.steamHasPendingDownloads == true { notes.append("Steam has Workshop downloads waiting for the game") }
        if let error = workshop.commandError { notes.append(error) }
        if let problem = (workshop.queue ?? workshop.updates?.queue)?.problem { notes.append("SubscriptionTransfer.xml can't be read: \(problem)") }
        if let failure = workshop.queueFailure { notes.append(failure.message) }
        return notes
    }

    /// The selected rows the table shows.
    private var selectedRows: [WorkshopRow] {
        guard let updates = workshop.updates else { return [] }
        return WorkshopRows(updates: updates, queue: workshop.queue ?? updates.queue, model: model, workshop: workshop, dateStyle: shownDate.style)
            .all.filter { selection.contains($0.id) }
    }

    /// The Workshop menu's commands, for the selected rows.
    private var commands: Set<SectionCommand> {
        var commands: Set<SectionCommand> = [.refresh, .subscribeByWorkshopID]
        let actions = RowActions(rows: selectedRows, workshop: workshop, coexistence: model.coexistence)
        if !actions.redownloadable.isEmpty { commands.insert(.redownload) }
        if actions.outOfDate.count == 1 { commands.insert(.openWorkshopPage) }
        if !actions.unsubscribable.isEmpty, !model.coexistence.refusesWrites { commands.insert(.unsubscribe) }
        if actions.canTakeOut, !model.coexistence.refusesWrites { commands.insert(.takeOutOfQueue) }
        return commands
    }

    private func perform(_ command: SectionCommand) {
        let actions = RowActions(rows: selectedRows, workshop: workshop, coexistence: model.coexistence)
        switch command {
        case .refresh: if !workshop.isRefreshing { Task { await workshop.refresh() } }
        case .subscribeByWorkshopID: isSubscribingByID = true
        case .redownload: actions.redownload()
        case .openWorkshopPage: if let id = actions.outOfDate.first?.workshopID, actions.outOfDate.count == 1 { openURL(workshopPageURL(id)) }
        case .unsubscribe: if !model.coexistence.refusesWrites { actions.unsubscribe() }
        case .takeOutOfQueue: if !model.coexistence.refusesWrites { actions.takeOut() }
        default: break
        }
    }
}

private struct ReloadKey: Equatable {
    let library: Library?
    let revision: Int
}

/// One row of the table: an out-of-date package, a subscribed item not downloaded, or an item
/// of the **Subscription queue**, or one the **Companion mod** has processed that waits for Steam.
private struct WorkshopRow: Identifiable {
    enum Kind {
        /// Out of date; `canRedownload` is false once it is gone from the Workshop, and
        /// `canUnsubscribe` false for a **Required mod**, or an item queued or waiting.
        case outOfDate(canRedownload: Bool, canUnsubscribe: Bool)
        case notDownloaded
        /// The change it is queued for, which Take Out of Queue asks again; `nil` once processed.
        case queued(QueuedSubscriptionChange?)
    }

    let kind: Kind
    let workshopID: WorkshopID
    let name: String
    let status: String
    let statusHelp: String

    var id: String {
        switch kind {
        case .outOfDate: "outOfDate-\(workshopID)"
        case .notDownloaded: "notDownloaded-\(workshopID)"
        case .queued: "queue-\(status)-\(workshopID)"
        }
    }
}

/// The table's rows, section by section.
private struct WorkshopRows {
    let outOfDate: [WorkshopRow]
    let notDownloaded: [WorkshopRow]
    let queued: [WorkshopRow]

    var all: [WorkshopRow] { outOfDate + notDownloaded + queued }
    var isEmpty: Bool { outOfDate.isEmpty && notDownloaded.isEmpty && queued.isEmpty }

    init(updates: WorkshopUpdates, queue: SubscriptionQueue, model: AppModel, workshop: WorkshopUpdatesModel, dateStyle: ShownDate.Style) {
        let library = model.library
        outOfDate = updates.outOfDate.map { package in
            let isRequired = library?.package(workshopID: package.id)?.isRequired ?? false
            let why = package.reasons.map { $0.explanation(dateStyle) }
            return WorkshopRow(
                kind: .outOfDate(
                    canRedownload: package.canRedownload,
                    canUnsubscribe: !isRequired && workshop.queue?.change(of: package.id) == nil && workshop.queue?.processedChange(of: package.id) == nil
                ),
                workshopID: package.id,
                name: workshopName(of: package.id, title: package.title, in: library),
                status: why.joined(separator: "; "),
                statusHelp: why.joined(separator: "\n")
            )
        }
        let notInFolder = "Subscribed, as the Companion mod or Steam last reported, but not in the Workshop folder"
        notDownloaded = updates.notDownloaded.map { id in
            WorkshopRow(kind: .notDownloaded, workshopID: id, name: workshopName(of: id, in: library), status: notInFolder, statusHelp: notInFolder)
        }
        func make(_ ids: [WorkshopID], status: String, queued: QueuedSubscriptionChange?) -> [WorkshopRow] {
            ids.map { WorkshopRow(kind: .queued(queued), workshopID: $0, name: workshopName(of: $0, in: library), status: status, statusHelp: status) }
        }
        queued = make(queue.subscribing, status: QueuedSubscriptionChange.subscribes.name, queued: .subscribes)
            + make(queue.unsubscribing, status: QueuedSubscriptionChange.unsubscribes.name, queued: .unsubscribes)
            + make(queue.processedSubscribing, status: QueuedSubscriptionChange.subscribes.waitingName, queued: nil)
            + make(queue.processedUnsubscribing, status: QueuedSubscriptionChange.unsubscribes.waitingName, queued: nil)
    }
}

/// What the context menu and the Workshop menu do to the rows chosen, each only to the rows it
/// can: Download Again to the out-of-date rows still on the Workshop and the items not
/// downloaded, Open Workshop Page to one out-of-date row, Unsubscribe to the out-of-date rows
/// that allow it, and Take Out of Queue to the items still queued.
private struct RowActions: View {
    @Environment(\.openURL) private var openURL
    let rows: [WorkshopRow]
    let workshop: WorkshopUpdatesModel
    let coexistence: Coexistence?

    var outOfDate: [WorkshopRow] {
        rows.filter { if case .outOfDate = $0.kind { true } else { false } }
    }

    var redownloadable: [WorkshopID] {
        rows.compactMap { row in
            switch row.kind {
            case .outOfDate(let canRedownload, _): canRedownload ? row.workshopID : nil
            case .notDownloaded: row.workshopID
            case .queued: nil
            }
        }
    }

    var unsubscribable: [WorkshopID] {
        rows.compactMap { if case .outOfDate(_, true) = $0.kind { $0.workshopID } else { nil } }
    }

    private func queued(_ change: QueuedSubscriptionChange) -> [WorkshopID] {
        rows.compactMap { row in
            if case .queued(let queued?) = row.kind, queued == change { row.workshopID } else { nil }
        }
    }

    var canTakeOut: Bool { !queued(.subscribes).isEmpty || !queued(.unsubscribes).isEmpty }

    func redownload() {
        let ids = redownloadable
        if !ids.isEmpty { Task { await workshop.run(WorkshopSteamCommand.redownload(ids)) } }
    }

    func unsubscribe() {
        let ids = unsubscribable
        if !ids.isEmpty { Task { await workshop.change(.unsubscribe(ids)) } }
    }

    /// Takes the queued items back out, by asking each change again.
    func takeOut() {
        let subscribing = queued(.subscribes)
        let unsubscribing = queued(.unsubscribes)
        Task {
            if !subscribing.isEmpty { await workshop.change(QueuedSubscriptionChange.subscribes.asked(subscribing)) }
            if !unsubscribing.isEmpty { await workshop.change(QueuedSubscriptionChange.unsubscribes.asked(unsubscribing)) }
        }
    }

    var body: some View {
        if !redownloadable.isEmpty {
            Button("Download Again", systemImage: "arrow.down", action: redownload)
                .help("Asks Steam to download the selected items again")
        }
        if !outOfDate.isEmpty {
            Button("Open Workshop Page", systemImage: "safari") {
                if let id = outOfDate.first?.workshopID { openURL(workshopPageURL(id)) }
            }
            .disabled(outOfDate.count != 1)
            .help("Opens the selected item's Workshop page in Steam")
            Button("Unsubscribe", systemImage: "minus.circle", action: unsubscribe)
                .disabled(unsubscribable.isEmpty || coexistence.refusesWrites)
                .help(coexistence.writeHelp(otherwise: "Unsubscribes from the selected items at next game start"))
        }
        if rows.contains(where: { if case .queued = $0.kind { true } else { false } }) {
            Button("Take Out of Queue", systemImage: "tray.and.arrow.up", action: takeOut)
                .disabled(!canTakeOut || coexistence.refusesWrites)
                .help(coexistence.writeHelp(otherwise: "Takes the selected items back out of SubscriptionTransfer.xml"))
        }
    }
}

private extension OutOfDateReason {
    func explanation(_ dateStyle: ShownDate.Style) -> String {
        switch self {
        case .newerManifest:
            "Steam has a newer version than the one downloaded"
        case .updatedOnServer(let serverUpdated, let newestLocalFile):
            // Skyve says only "maybe" out of date when the local files are under a day older.
            "\(serverUpdated.timeIntervalSince(newestLocalFile) < 24 * 3600 ? "Maybe updated" : "Updated") on the Workshop \(serverUpdated.formatted(dateStyle)); newest local file \(newestLocalFile.formatted(dateStyle))"
        case .partiallyDownloaded(let serverSize, let localSize):
            "Partially downloaded: \(localSize.formatted(.byteCount(style: .file))) of \(serverSize.formatted(.byteCount(style: .file)))"
        case .removedFromWorkshop:
            "Removed from the Workshop; it can no longer be downloaded"
        }
    }
}

/// Subscribe All and Unsubscribe All of the **Workshop ids** typed or pasted in, with what each
/// would queue and leave out, and the bytes it would write into `SubscriptionTransfer.xml`.
private struct SubscribeByWorkshopIDSheet: View {
    let core: Core
    let revision: Int
    let library: Library?
    let workshop: WorkshopUpdatesModel
    let coexistence: Coexistence?
    @State private var idText = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Workshop ids or links", text: $idText, prompt: Text("Workshop ids or links"), axis: .vertical)
                        .lineLimit(4...8)
                        .labelsHidden()
                        .accessibilityLabel("Workshop ids or links")
                } footer: {
                    Text("Each run of 8 to 20 digits counts as one Workshop id, as in Skyve.")
                }
                Section {
                    BulkSubscriptionControls(
                        ids: WorkshopID.ids(in: idText),
                        core: core,
                        revision: revision,
                        library: library,
                        workshop: workshop,
                        coexistence: coexistence
                    )
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Subscribe by Workshop ID")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationSizing(.form)
    }
}
