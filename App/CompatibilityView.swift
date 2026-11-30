import SkyveCore
import SwiftUI
import UniformTypeIdentifiers

/// The **Compatibility report** under the snapshot it comes from, filtered, searched and sorted
/// as the player chooses, grouped by severity or category, or another player's report while the
/// player looks at one.
struct CompatibilityView: View {
    @Bindable var model: CompatibilityModel
    @State private var confirmsApplyAll = false
    @State private var confirmsReset = false
    @State private var isChoosingReport = false
    @AppStorage(TreatOptionalAsRequiredSetting.key) private var treatsOptionalAsRequired = false
    /// The bulk change the player asked for, until they confirm.
    @State private var bulkRequest: CompatibilityBulkRequest?

    /// The items Apply All acts on: the top action that writes of each package shown.
    private var recommended: [CompatibilityItem.ID] {
        CompatibilityReport.recommendedActions(among: model.listing?.itemsOfShownPackages ?? [])
    }

    /// Why writes are refused now, from the report's previews.
    private var refusal: ReadOnlyReason? {
        model.report?.items.lazy.compactMap(\.preview).compactMap(\.refusal).first
    }

    var body: some View {
        Group {
            if let otherReport = model.otherReport {
                CompatibilityOtherReportView(report: otherReport, problem: model.otherReportProblem) { model.closeOtherReport() }
            } else {
                ownReport
            }
        }
        .navigationTitle("Compatibility")
        .toolbar {
            if model.otherReport == nil {
                ownReportToolbar
            }
        }
        .sectionCommands(model.isRefreshingSteam ? [.importReport] : [.importReport, .refresh])
        .onSectionCommand { command in
            switch command {
            case .importReport: isChoosingReport = true
            case .refresh: if !model.isRefreshingSteam { Task { await model.refreshSteam() } }
            default: break
            }
        }
        .fileImporter(isPresented: $isChoosingReport, allowedContentTypes: Self.reportTypes) { result in
            if case .success(let file) = result { model.importOtherReport(from: file) }
        }
        .confirmationDialog("Reset every snooze?", isPresented: $confirmsReset) {
            Button("Reset Snoozes", role: .destructive) { Task { await model.resetSnoozes() } }
        } message: {
            Text("Every snoozed item counts again, those snoozed in Wine Skyve included.")
        }
        .confirmationDialog(
            bulkRequest?.title ?? "",
            isPresented: Binding(isPresent: $bulkRequest),
            presenting: bulkRequest
        ) { request in
            Button(request.button, role: .destructive) {
                Task { await model.perform(request.action, on: request.items) }
            }
        } message: { request in
            Text(request.message)
        }
        .confirmationDialog("Apply \(recommended.count) suggested \(recommended.count == 1 ? "action" : "actions")?", isPresented: $confirmsApplyAll) {
            Button("Apply All") { Task { await model.perform(recommended) } }
        } message: {
            Text("The current playset is edited and then applied, and items to subscribe to or unsubscribe from are queued for the next game start. Required mods are never left out.")
        }
        .task(id: ReportSettings(scope: model.scope, treatsOptionalAsRequired: treatsOptionalAsRequired)) { await model.rebuild() }
    }

    /// What the report is rebuilt for when it changes.
    private struct ReportSettings: Hashable {
        var scope: CompatibilityScope
        var treatsOptionalAsRequired: Bool
    }

    private static let reportTypes = Core.importableReportExtensions.compactMap { UTType(filenameExtension: $0) }

    private var ownReport: some View {
        List(selection: $model.selection) {
            Section("Snapshot") {
                SnapshotSummary(model: model)
            }
            if let report = model.report, let listing = model.listing {
                if report.listedItems.isEmpty {
                    ContentUnavailableView(
                        "No problems found",
                        systemImage: "checkmark.shield",
                        description: Text(report.snapshot == nil
                            ? "With no snapshot, only Steam's data is checked. Refresh from Steam to check it."
                            : "Nothing in the snapshot or Steam's data flags what's in use.")
                    )
                } else if listing.items.isEmpty {
                    ContentUnavailableView(
                        "No matching items",
                        systemImage: "line.3.horizontal.decrease.circle",
                        description: Text("No item matches the search and severity chosen.")
                    )
                }
                ForEach(listing.sections) { section in
                    Section {
                        ForEach(section.items, content: row)
                    } header: {
                        SectionHeader(group: section.group, count: section.items.count)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        // The right-clicked items' packages, as the Actions menu's first section.
        .contextMenu(forSelectionType: CompatibilityItem.ID.self) { ids in
            if let items = model.listing?.selectedItems(ids), !items.isEmpty {
                CompatibilityPackageActions(model: model, refusal: refusal, items: items, isSelection: true) { bulkRequest = $0 }
            }
        }
        .focusedSceneValue(\.compatibilitySortOrder, $model.filter.sortOrder)
        .copyable(Clipboard.payload(model.listing?.selectedItems(model.selection).map { "\($0.packageName): \($0.message)" } ?? []))
        .navigationSubtitle(subtitle)
        .searchable(text: $model.filter.searchText, prompt: "Search names and messages")
    }

    @ToolbarContentBuilder
    private var ownReportToolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Check", selection: $model.scope) {
                Text("Current Playset").tag(CompatibilityScope.currentPlayset)
                Text("Game Files").tag(CompatibilityScope.installed)
            }
            .pickerStyle(.segmented)
            .help("Check the current playset's selection, or what the game loads now")
        }
        ToolbarItemGroup {
            CompatibilityListOptions(filter: $model.filter)
                .labelStyle(.titleAndIcon)
            CompatibilityActionsMenu(
                model: model,
                refusal: refusal,
                request: { bulkRequest = $0 },
                requestSnoozeReset: { confirmsReset = true },
                importReport: { isChoosingReport = true }
            )
            .labelStyle(.titleAndIcon)
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Apply All", systemImage: "wand.and.stars") { confirmsApplyAll = true }
                .labelStyle(.titleAndIcon)
                .disabled(recommended.isEmpty || refusal != nil || model.isPerforming)
                .help(refusal.map { "Read-only mode: \($0.message)" } ?? "Runs the top suggested action of each package shown: edits the current playset, which is then applied, and the Subscription queue")
        }
    }

    private var subtitle: String {
        guard let listed = model.report?.listedItems.count, let shown = model.listing?.items.count else { return "" }
        return shown == listed ? "\(listed) items" : "\(shown) of \(listed) items"
    }

    private func row(_ item: CompatibilityItem) -> some View {
        CompatibilityItemRow(
            item: item,
            isPerforming: model.isPerforming,
            perform: { ids in Task { await model.perform(ids) } },
            snooze: { snoozed in Task { await model.setSnoozed(snoozed, for: [item]) } }
        )
    }
}

/// A group's heading: its severity, category, or the snoozed items, with how many it holds.
private struct SectionHeader: View {
    let group: CompatibilityListing.Group
    let count: Int

    var body: some View {
        switch group {
        case .severity(let severity):
            Label("\(severity.description) (\(count))", systemImage: severity.systemImage)
                .foregroundStyle(severity.color)
        case .category(let category):
            Text("\(category.rawValue) (\(count))")
        case .all:
            Text("Items (\(count))")
        case .snoozed:
            Label("Snoozed (\(count))", systemImage: "moon.zzz")
                .foregroundStyle(.secondary)
        }
    }
}

/// The report's first section's rows: when the snapshot was imported, when Steam's details were
/// fetched, any problem, and the buttons that import it again or refresh Steam's data.
private struct SnapshotSummary: View {
    let model: CompatibilityModel
    @Environment(\.shownDate) private var shownDate

    var body: some View {
        Group {
            switch model.snapshot {
            case .imported(let snapshot):
                summary("Imported \(snapshot.importedAt.formatted(shownDate.style))",
                        "\(snapshot.packageCount) reviewed items from Wine Skyve in the \(snapshot.bottle) bottle. It doesn't update by itself, so it ages from this date.")
            case .notImported:
                summary("No snapshot imported", model.catalogues.isEmpty
                    ? "No CrossOver bottle holds Wine Skyve's compatibility catalogue, so only Steam's data is checked, without required items."
                    : "Import Wine Skyve's compatibility catalogue to check against it.")
            case .unreadable(let message):
                summary("The snapshot can't be read", message)
            }
            if let date = model.report?.steamDetailsDate {
                Text("Steam's item details fetched \(date, format: shownDate.style).")
                    .foregroundStyle(.secondary)
            }
            ForEach([model.problem, model.actionProblem, model.otherReportProblem].compactMap(\.self), id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Re-import from Wine Skyve", systemImage: "square.and.arrow.down") {
                    Task { await model.reimport() }
                }
                .disabled(model.catalogues.isEmpty)
                .help("Copies Wine Skyve's compatibility catalogue into this app again. The bottle is only read.")
                Button("Refresh from Steam", systemImage: "arrow.clockwise") {
                    Task { await model.refreshSteam() }
                }
                .disabled(model.isRefreshingSteam)
                .help("Fetches Steam's public details of the installed Workshop items")
                if model.isRefreshingSteam { ProgressView().controlSize(.small) }
            }
        }
        .selectionDisabled()
    }

    private func summary(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary)
        }
    }
}

/// One problem: what's wrong, what it names, and the action it suggests.
struct CompatibilityItemRow: View {
    let item: CompatibilityItem
    var showsPackage = true
    var isPerforming = false
    /// Runs the item's action; `nil` where the row only shows it.
    var perform: (([CompatibilityItem.ID]) -> Void)?
    /// Snoozes or unsnoozes the item; `nil` where the row only shows it.
    var snooze: ((Bool) -> Void)?

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: item.severity.systemImage)
                    .foregroundStyle(item.severity.color)
                    .accessibilityLabel(item.severity.description)
                if showsPackage {
                    Text(item.packageName).font(.headline)
                }
                Text(item.category.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if item.isSnoozed {
                    Text("Snoozed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if item.source == .steam {
                    Text("Steam rule")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(item.message)
            if let note = item.note {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            if !item.related.isEmpty || !item.dlcs.isEmpty {
                CompatibilityItemLinks(related: item.related, dlcs: item.dlcs)
            }
            HStack(alignment: .top) {
                if let action = item.action {
                    // Skyve marks an item that asks to check a mod's settings as done by snoozing it.
                    if action == .configure, let snooze, !item.isSnoozed {
                        Button("Mark as Checked") { snooze(true) }
                    } else {
                        ActionPreview(action: action, preview: item.preview, isPerforming: isPerforming, perform: perform.map { perform in { perform([item.id]) } })
                    }
                }
                if let snooze, item.canSnooze, item.action != .configure || item.isSnoozed {
                    Button(item.isSnoozed ? "Unsnooze" : "Snooze") { snooze(!item.isSnoozed) }
                        .help(item.isSnoozed ? "Counts this item again" : "Keeps this item in the report without counting it toward the package's severity")
                }
            }
        }
    }
}

/// A suggested action. An action that writes shows what it changes, with its button where the
/// row can run it.
private struct ActionPreview: View {
    let action: CompatibilityAction
    let preview: CompatibilityActionPreview?
    let isPerforming: Bool
    let perform: (() -> Void)?

    var body: some View {
        if let preview {
            DisclosureGroup {
                ForEach(preview.changes, id: \.self) { change in
                    LabeledContent(change.file, value: change.change)
                        .font(.callout)
                }
            } label: {
                HStack {
                    if preview.isQueued {
                        Label("Queued for the next game start", systemImage: "clock")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if let perform {
                        Button(action.title, action: perform)
                            .disabled(preview.refusal != nil || isPerforming)
                    } else {
                        Text("Suggested: \(action.title)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .help(preview.refusal.map { "Read-only mode: \($0.message)" } ?? "Edits the current playset, which is then applied, and queues Workshop changes for the next game start")
            }
        } else {
            Text("Suggested: \(action.title)")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// A package's worst compatibility severity, as a small icon.
struct CompatibilityBadge: View {
    let severity: CompatibilitySeverity?

    var body: some View {
        // As in Skyve's report, Info alone isn't flagged.
        if let severity, severity > .info {
            Image(systemName: severity.systemImage)
                .foregroundStyle(severity.color)
                .help(severity.description)
                .accessibilityLabel("Compatibility: \(severity.description)")
        }
    }
}

extension CompatibilitySeverity {
    var systemImage: String {
        switch self {
        case .info: "info.circle"
        case .caution: "exclamationmark.circle"
        case .missingDependency: "puzzlepiece"
        case .warning: "exclamationmark.triangle"
        case .critical: "xmark.octagon"
        }
    }

    var color: Color {
        switch self {
        case .info: .secondary
        case .caution: .yellow
        case .missingDependency: .orange
        case .warning: .orange
        case .critical: .red
        }
    }
}
