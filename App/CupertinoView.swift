import AppKit
import SkyveCore
import SwiftUI

/// The **Cupertino report** from Cupertino's last game session: its fixes, the warnings, the
/// mod advisories and the checks that passed.
///
/// It reads the report when shown, then again each time ``Core/changes()`` reports
/// ``Change/cupertino``.
struct CupertinoView: View {
    let model: AppModel
    @State private var cupertino: Cupertino?

    var body: some View {
        Group {
            if let cupertino {
                switch cupertino.report {
                case .report(let report):
                    CupertinoReportForm(report: report, summary: cupertino.summary)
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
        .task { await follow(model.core) }
    }

    /// Reads the report, then rereads it on each change to it, until the view goes away.
    private func follow(_ core: Core) async {
        // Subscribe before the first read, so a change during it is not missed.
        let changes = core.changes()
        cupertino = await core.cupertino()
        for await batch in changes where batch.contains(.cupertino) || batch.contains(.rescanAll) {
            let fresh = await core.cupertino()
            if fresh != cupertino { cupertino = fresh }
        }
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
/// a bar under the table.
private struct CupertinoReportForm: View {
    let report: CupertinoReport
    let summary: String
    @State private var shown = CupertinoTable.fixes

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
        Table(report.fixes) {
            TableColumn("Fix") { fix in
                Text(fix.id).fontDesign(.monospaced).textSelection(.enabled)
            }
            .width(min: 160, ideal: 260, max: 340)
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
        Table(of: CheckRow.self) {
            TableColumn("Status") { row in
                Label {
                    Text(row.check.status.name)
                } icon: {
                    Image(systemName: row.check.status.systemImage).foregroundStyle(row.check.status.tint)
                }
            }
            .width(min: 90, ideal: 110, max: 140)
            TableColumn("Check") { row in
                Text(row.check.name).fontDesign(.monospaced).foregroundStyle(.secondary)
            }
            .width(min: 140, ideal: 240, max: 320)
            TableColumn("Detail") { row in
                Text(row.check.detail ?? "")
                    .textSelection(.enabled)
                    .help(row.check.detail ?? "")
            }
        } rows: {
            CheckSection(title: "Warnings", checks: report.warnings)
            CheckSection(title: "Mod advisories", checks: report.modAdvisories)
            CheckSection(title: "Passed checks", checks: report.passedChecks)
        }
    }
}

/// One check, keyed by its list and place, since a check's name can repeat.
private struct CheckRow: Identifiable {
    let id: String
    let check: CupertinoReport.Check
}

/// One list of checks as a section of the checks table, its count in the header.
private struct CheckSection: @MainActor TableRowContent {
    let title: String
    let checks: [CupertinoReport.Check]

    var tableRowBody: some TableRowContent<CheckRow> {
        Section("\(title) (\(checks.count))") {
            ForEach(checks.indices, id: \.self) { index in
                TableRow(CheckRow(id: "\(title) \(index)", check: checks[index]))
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
