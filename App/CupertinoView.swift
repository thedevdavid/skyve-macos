import AppKit
import SkyveCore
import SwiftUI

/// The **Cupertino report** from Cupertino's last game session: its fixes, the warnings, the
/// mod advisories and the checks that passed, each fix and advisory described by the installed
/// Cupertino's **Fix catalog** when it lists it.
///
/// ``CupertinoModel`` keeps the report current, for the menu bar too.
struct CupertinoView: View {
    let model: AppModel

    var body: some View {
        Group {
            if let cupertino = CupertinoModel.shared(for: model.core).cupertino {
                switch cupertino.report {
                case .report(let report):
                    CupertinoReportForm(
                        report: report,
                        catalog: cupertino.fixCatalog,
                        library: model.library,
                        summary: cupertino.summary
                    )
                case .notFound:
                    CupertinoMissing(cupertino: cupertino)
                case .unreadable(let reason):
                    ContentUnavailableView {
                        Label(cupertino.summary, systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(reason)
                    } actions: {
                        RevealCupertinoButton(cupertino: cupertino)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Cupertino")
    }
}

private struct CupertinoMissing: View {
    let cupertino: Cupertino

    var body: some View {
        ContentUnavailableView {
            Label(cupertino.summary, systemImage: "wrench.and.screwdriver")
        } description: {
            Text("Cupertino writes its report each time the game starts with it enabled.")
        } actions: {
            RevealCupertinoButton(cupertino: cupertino)
        }
    }
}

/// Shows Cupertino's local mod folder in Finder, or the local mods folder when it isn't there.
private struct RevealCupertinoButton: View {
    let cupertino: Cupertino

    var body: some View {
        if let folder = cupertino.installFolder {
            Button("Show Cupertino in Finder") { reveal(folder) }
        } else {
            Button("Show the Mods Folder in Finder") { reveal(cupertino.localModsFolder) }
        }
    }

    private func reveal(_ folder: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}

/// Which of the report's tables shows.
private enum CupertinoTable: Hashable {
    case fixes, checks
}

/// The report's fixes or its checks as a table across the content area, picked in the
/// toolbar, with the summary in the window's subtitle and the session's playset and platform in
/// a bar under the table. The inspector describes the selected row.
private struct CupertinoReportForm: View {
    let report: CupertinoReport
    let catalog: CupertinoFixCatalog?
    let library: Library?
    let summary: String
    @State private var shown = CupertinoTable.fixes
    @State private var fixSelection: CupertinoReport.Fix.ID?
    @State private var checkSelection: CheckRow.ID?
    @State private var isInspectorPresented = false

    var body: some View {
        Group {
            switch shown {
            case .fixes: fixes
            case .checks: checks
            }
        }
        .navigationSubtitle(summary)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Show", selection: $shown) {
                    Text("Fixes (\(report.fixes.count))").tag(CupertinoTable.fixes)
                    Text("Checks (\(report.checks.count))").tag(CupertinoTable.checks)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ToolbarItem {
                // View > Show Inspector (⌃⌘I) toggles it too.
                Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $isInspectorPresented)
                    .labelStyle(.titleAndIcon)
                    .help("Show or hide the inspector")
            }
        }
        .onChange(of: fixSelection) { _, id in
            if id != nil { isInspectorPresented = true }
        }
        .onChange(of: checkSelection) { _, id in
            if id != nil { isInspectorPresented = true }
        }
        .inspector(isPresented: $isInspectorPresented) {
            Group {
                switch shown {
                case .fixes:
                    if let fix = report.fixes.first(where: { $0.id == fixSelection }) {
                        FixInspector(fix: fix, entry: catalog?.entry(for: fix), library: library)
                    } else {
                        ContentUnavailableView("No selection", systemImage: "sidebar.trailing")
                    }
                case .checks:
                    if let row = checkRows.first(where: { $0.id == checkSelection }) {
                        CheckInspector(check: row.check, entry: catalog?.entry(for: row.check), library: library)
                    } else {
                        ContentUnavailableView("No selection", systemImage: "sidebar.trailing")
                    }
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 320)
        }
        .safeAreaBar(edge: .bottom) {
            VStack(alignment: .leading) {
                if report.isSafeMode {
                    Label("Safe mode: Cupertino held its fixes back this session", systemImage: "shield.lefthalf.filled")
                        .foregroundStyle(.orange)
                }
                if report.isNewerSchema {
                    Label("This report uses a newer format; some details may be missing", systemImage: "info.circle")
                }
                Text("Playset \(report.playset ?? "None") · \(report.platform ?? "Unknown platform")")
                    .textSelection(.enabled)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private var fixes: some View {
        Table(report.fixes, selection: $fixSelection) {
            TableColumn("Fix") { fix in
                if let entry = catalog?.entry(for: fix) {
                    Text(entry.title).help(fix.id)
                } else {
                    Text(fix.id).fontDesign(.monospaced)
                }
            }
            .width(min: 180, ideal: 320, max: 420)
            TableColumn("Mod") { fix in
                Text(modNames(catalog?.entry(for: fix)))
                    .foregroundStyle(.secondary)
            }
            .width(min: 100, ideal: 160, max: 260)
            TableColumn("State") { fix in
                Text(fix.state.title).foregroundStyle(fix.state.tint)
            }
            .width(min: 90, ideal: 120, max: 180)
            TableColumn("Reason") { fix in
                Text(fix.reason ?? "")
                    .foregroundStyle(.secondary)
                    .help(fix.reason ?? "")
            }
        }
    }

    private var checks: some View {
        Table(of: CheckRow.self, selection: $checkSelection) {
            TableColumn("Status") { row in
                Label {
                    Text(row.check.status.name)
                } icon: {
                    Image(systemName: row.check.status.systemImage).foregroundStyle(row.check.status.tint)
                }
            }
            .width(min: 90, ideal: 110, max: 140)
            TableColumn("Check") { row in
                if let entry = catalog?.entry(for: row.check) {
                    Text(entry.title).help(row.check.name)
                } else {
                    Text(row.check.name).fontDesign(.monospaced).foregroundStyle(.secondary)
                }
            }
            .width(min: 140, ideal: 260, max: 360)
            TableColumn("Mod") { row in
                Text(modNames(catalog?.entry(for: row.check)))
                    .foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 140, max: 240)
            TableColumn("Detail") { row in
                Text(row.check.detail ?? "")
                    .textSelection(.enabled)
                    .help(row.check.detail ?? "")
            }
        } rows: {
            ForEach(checkSections, id: \.title) { section in
                Section("\(section.title) (\(section.rows.count))") {
                    ForEach(section.rows) { TableRow($0) }
                }
            }
        }
    }

    /// The checks table's sections: the warnings, the mod advisories and the checks that passed.
    private var checkSections: [(title: String, rows: [CheckRow])] {
        [("Warnings", report.warnings), ("Mod advisories", report.modAdvisories), ("Passed checks", report.passedChecks)]
            .map { title, checks in
                (title, checks.indices.map { CheckRow(id: "\(title) \($0)", check: checks[$0]) })
            }
    }

    private var checkRows: [CheckRow] { checkSections.flatMap(\.rows) }

    /// The names of the mods a catalog entry is about, as the library names the installed ones.
    private func modNames(_ entry: CupertinoFixCatalog.Entry?) -> String {
        (entry?.targetWorkshopIDs ?? [])
            .map { library?.package(workshopID: $0)?.displayName ?? "Workshop item \($0)" }
            .formatted(.list(type: .and))
    }
}

/// One check, keyed by its list and place, since a check's name can repeat.
private struct CheckRow: Identifiable {
    let id: String
    let check: CupertinoReport.Check
}

/// One fix: its state in the report, and what the **Fix catalog** says about it.
private struct FixInspector: View {
    let fix: CupertinoReport.Fix
    let entry: CupertinoFixCatalog.Entry?
    let library: Library?

    var body: some View {
        Form {
            Section {
                Text(entry?.title ?? fix.id).font(.headline).textSelection(.enabled)
                LabeledContent("Id") { Text(fix.id).fontDesign(.monospaced).textSelection(.enabled) }
                LabeledContent("State") { Text(fix.state.title).foregroundStyle(fix.state.tint) }
                if let reason = fix.reason {
                    LabeledContent("Reason") { Text(reason).textSelection(.enabled) }
                }
            }
            CatalogEntrySections(entry: entry, library: library, missing: "The installed Cupertino doesn't describe this fix.")
        }
        .formStyle(.grouped)
    }
}

/// One check: its status and detail in the report, and for a mod advisory what the
/// **Fix catalog** says about it.
private struct CheckInspector: View {
    let check: CupertinoReport.Check
    let entry: CupertinoFixCatalog.Entry?
    let library: Library?

    var body: some View {
        Form {
            Section {
                Text(entry?.title ?? check.name).font(.headline).textSelection(.enabled)
                LabeledContent("Check") { Text(check.name).fontDesign(.monospaced).textSelection(.enabled) }
                LabeledContent("Status") { Text(check.status.name).foregroundStyle(check.status.tint) }
                if let detail = check.detail {
                    Text(detail).textSelection(.enabled)
                }
            }
            if check.isModAdvisory {
                CatalogEntrySections(entry: entry, library: library, missing: "The installed Cupertino doesn't describe this advisory.")
            }
        }
        .formStyle(.grouped)
    }
}

/// What the **Fix catalog** says about a fix or advisory: its description, severity and
/// evidence, and the mods it is about. An installed mod shows its package; one that isn't
/// opens its Workshop page.
private struct CatalogEntrySections: View {
    let entry: CupertinoFixCatalog.Entry?
    let library: Library?
    let missing: String
    @Environment(\.showPackage) private var showPackage
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let entry {
            Section("About") {
                if let description = entry.description {
                    Text(description).textSelection(.enabled)
                }
                if let severity = entry.severity {
                    LabeledContent("Severity") { Text(severity.title).foregroundStyle(severity.tint) }
                }
                if let evidence = entry.evidence {
                    Link("Open Evidence", destination: evidence)
                        .help(evidence.absoluteString)
                }
            }
            if !entry.targetWorkshopIDs.isEmpty {
                Section("Mods") {
                    ForEach(entry.targetWorkshopIDs, id: \.self) { id in
                        if let package = library?.package(workshopID: id), let showPackage {
                            Button(package.displayName) { showPackage(package.id) }
                                .help("Shows this package")
                        } else {
                            Button("Workshop item \(id.description) (not installed)") { openURL(workshopPageURL(id)) }
                                .help("Opens the item's page in Steam")
                        }
                    }
                    .buttonStyle(.link)
                }
            }
        } else {
            Section {
                Text(missing).foregroundStyle(.secondary)
            }
        }
    }
}

private extension CupertinoReport.FixState {
    var title: String {
        switch self {
        case .notApplicable: "Not applicable"
        case .applied: "Applied"
        case .appliedTentative: "Applied (untested build)"
        case .skipped: "Skipped"
        case .failed: "Failed"
        case .disabled: "Disabled"
        case .superseded: "Superseded"
        case .needsRestart: "Needs restart"
        case .needsReverification: "Needs reverification"
        case .other(let name): name
        }
    }

    var tint: Color {
        switch self {
        case .applied: .green
        case .appliedTentative, .needsRestart, .needsReverification: .orange
        case .failed: .red
        default: .secondary
        }
    }
}

private extension CupertinoFixCatalog.Severity {
    var title: String {
        switch self {
        case .minor: "Minor"
        case .major: "Major"
        case .critical: "Critical"
        case .other(let name): name
        }
    }

    var tint: Color {
        switch self {
        case .critical: .red
        case .major: .orange
        case .minor, .other: .secondary
        }
    }
}

private extension CupertinoReport.CheckStatus {
    var name: String {
        switch self {
        case .pass: "Passed"
        case .warn: "Warning"
        case .fail: "Failed"
        case .notApplicable: "Not applicable"
        case .other(let status): status
        }
    }

    var systemImage: String {
        switch self {
        case .pass: "checkmark.circle"
        case .warn: "exclamationmark.triangle"
        case .fail: "xmark.octagon"
        case .notApplicable, .other: "minus.circle"
        }
    }

    var tint: Color {
        switch self {
        case .pass: .green
        case .warn: .orange
        case .fail: .red
        case .notApplicable, .other: .secondary
        }
    }
}
