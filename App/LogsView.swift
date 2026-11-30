import AppKit
import SkyveCore
import SwiftUI
import UniformTypeIdentifiers

/// The game log's exceptions and errors as a list above the game's, the Companion mod's, the
/// mods' and Steam's log files as a table, the folders Skyve's Help & Logs panel opens, and a
/// viewer for any `.log` or `.zip` the player opens. Logs aren't watched, so it reads them when
/// shown and on Refresh.
struct LogsView: View {
    let model: AppModel
    @State private var logs: Logs?
    @State private var revision = 0
    @State private var isChoosingLog = false
    @State private var opened: LogTraceSheet.Opened?

    var body: some View {
        Group {
            if let logs {
                VSplitView {
                    List {
                        IssuesSection(logs: logs)
                    }
                    FilesTable(files: logs.files)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Logs")
        .navigationSubtitle(logs.map { "\($0.files.count) log files" } ?? "")
        .toolbar {
            ToolbarItemGroup(placement: .secondaryAction) {
                Button("Open Log…", systemImage: "doc.text.magnifyingglass") { isChoosingLog = true }
                    .labelStyle(.titleAndIcon)
                    .help("Show the crashes, errors and warnings in a .log file or a .zip of logs")
                // The folders Skyve's Help & Logs panel opens.
                Menu("Show in Finder", systemImage: "folder") {
                    if let gameLog = logs?.gameLog {
                        Button("Game Log Folder") { NSWorkspace.shared.activateFileViewerSelecting([gameLog.url]) }
                            .help("Show Player.log in its folder in Finder")
                    }
                    Button("Game Data Folder") { NSWorkspace.shared.open(model.core.roots.gameData) }
                        .help("Open the game's data folder, which holds the Skyve folder")
                }
                .labelStyle(.titleAndIcon)
                .help("Show the game's log or data folder in Finder")
                Button("Refresh", systemImage: "arrow.clockwise") { revision += 1 }
                    .labelStyle(.titleAndIcon)
                    .help("Read the logs again")
            }
        }
        // View > Refresh (⌘R) reads them again too.
        .sectionCommands([.refresh])
        .onSectionCommand { command in
            if command == .refresh { revision += 1 }
        }
        .fileImporter(isPresented: $isChoosingLog, allowedContentTypes: [.log, .zip]) { result in
            if case .success(let file) = result { opened = LogTraceSheet.Opened(file: file) }
        }
        .sheet(item: $opened) { opened in
            LogTraceSheet(core: model.core, opened: opened)
        }
        .task(id: revision) {
            let fresh = await model.core.logs()
            if fresh != logs { logs = fresh }
        }
    }
}

private struct IssuesSection: View {
    let logs: Logs

    var body: some View {
        Section {
            if logs.gameLog == nil {
                Text("No game log yet. The game writes Player.log in ~/Library/Logs/Unity when it starts.")
                    .foregroundStyle(.secondary)
            } else if logs.gameLogIssues.isEmpty {
                Label("No exceptions or errors", systemImage: "checkmark.circle")
            } else {
                ForEach(logs.gameLogIssues.enumerated(), id: \.offset) { _, issue in
                    IssueRow(issue: issue)
                }
                if logs.unlistedIssueCount > 0 {
                    Text("\(logs.unlistedIssueCount) less frequent messages aren't listed.")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Game log")
        } footer: {
            if let gameLog = logs.gameLog {
                Text("\(logs.exceptionCount) exceptions and \(logs.errorCount) errors in \(gameLog.name)")
            }
        }
    }
}

private struct IssueRow: View {
    let issue: LogIssue

    var body: some View {
        let label = HStack(alignment: .firstTextBaseline) {
            Image(systemName: issue.kind == .exception ? "exclamationmark.octagon" : "exclamationmark.triangle")
                .foregroundStyle(issue.kind == .exception ? .red : .orange)
                .accessibilityLabel(issue.kind == .exception ? "Exception" : "Error")
            Text(issue.message).lineLimit(3).textSelection(.enabled)
            Spacer()
            Text("\(issue.count)×").monospacedDigit().foregroundStyle(.secondary)
                .accessibilityLabel("\(issue.count) times")
        }
        if issue.stackTrace.isEmpty {
            label
        } else {
            DisclosureGroup {
                Text(issue.stackTrace.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            } label: {
                label
            }
        }
    }
}

/// The log files, each with Open, Copy, Show in Finder and Share in its context menu, and
/// dragged out as the file itself.
private struct FilesTable: View {
    @Environment(\.shownDate) private var shownDate
    let files: [LogFile]
    @State private var selection = Set<LogFile.ID>() // swiftlint:disable:this unused_declaration - read through its `$` binding only

    var body: some View {
        Table(of: LogFile.self, selection: $selection) {
            TableColumn("Name") { file in
                Text(file.name)
            }
            .width(min: 140, ideal: 220)
            TableColumn("Kind") { file in
                Text(file.kind.title).foregroundStyle(.secondary)
            }
            .width(min: 90, ideal: 140)
            TableColumn("Size") { file in
                Text(file.size, format: .byteCount(style: .file)).monospacedDigit()
            }
            .width(min: 60, ideal: 80)
            .alignment(.trailing)
            TableColumn("Modified") { file in
                if let modified = file.modified {
                    Text(modified, format: shownDate.style)
                }
            }
            .width(min: 100, ideal: 160)
        } rows: {
            ForEach(files) { file in
                TableRow(file)
                    .draggable(file.url)
            }
        }
        .contextMenu(forSelectionType: LogFile.ID.self) { urls in
            if !urls.isEmpty {
                let names = files.filter { urls.contains($0.id) }.map(\.name).formatted(.list(type: .and))
                Button("Open", systemImage: "arrow.up.forward.app") {
                    for url in urls { NSWorkspace.shared.open(url) }
                }
                .help("Open \(names)")
                if urls.count == 1, let url = urls.first {
                    Button("Copy", systemImage: "doc.on.doc") {
                        Clipboard.copy(file: url)
                    }
                    .help("Copy \(names), to paste it into a message or a folder")
                }
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(Array(urls))
                }
                .help("Show \(names) in its folder in Finder")
                ShareLink(items: Array(urls))
            }
        } primaryAction: { urls in
            for url in urls { NSWorkspace.shared.open(url) }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView("No logs found", systemImage: "doc.text")
            }
        }
    }
}
