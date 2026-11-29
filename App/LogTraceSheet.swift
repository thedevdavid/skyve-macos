import SkyveCore
import SwiftUI

/// A `.log` or `.zip` the player opened, as its traces: one row per crash, stack trace, error
/// or warning, as Skyve's Help & Logs viewer lists them. Opening it only reads the file.
struct LogTraceSheet: View {
    struct Opened: Identifiable {
        var file: URL
        var id: URL { file }
    }

    let core: Core
    let opened: Opened
    @State private var result: Result<LogTraces, LogTraceFailure>?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch result {
                case nil:
                    ProgressView("Reading \(opened.file.lastPathComponent)…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failure(let failure):
                    ContentUnavailableView(opened.file.lastPathComponent, systemImage: "doc.questionmark", description: Text(failure.message))
                case .success(let traces) where traces.traces.isEmpty:
                    ContentUnavailableView(
                        traces.logs.isEmpty ? "No logs in this zip" : "No crashes, errors or warnings",
                        systemImage: traces.logs.isEmpty ? "doc.zipper" : "checkmark.circle",
                        description: Text(traces.logs.joined(separator: ", "))
                    )
                case .success(let traces):
                    TraceList(traces: traces)
                }
            }
            .navigationTitle(opened.file.lastPathComponent)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 720, idealWidth: 900, minHeight: 480, idealHeight: 640)
        .task(id: opened.id) {
            do throws(LogTraceFailure) {
                result = .success(try await core.logTraces(in: opened.file))
            } catch {
                result = .failure(error)
            }
        }
    }
}

private struct TraceList: View {
    let traces: LogTraces

    var body: some View {
        List {
            Section {
                ForEach(traces.traces.enumerated(), id: \.offset) { _, trace in
                    TraceRow(trace: trace, showsLog: traces.logs.count > 1)
                }
            } header: {
                Text("\(traces.fileName): \(traces.traceCount) crashes, stack traces, errors and warnings")
            } footer: {
                if traces.traceCount > traces.traces.count {
                    Text("\(traces.traces.count) of \(traces.traceCount) are listed, crashes and stack traces first.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct TraceRow: View {
    let trace: LogTrace
    let showsLog: Bool

    var body: some View {
        let label = HStack(alignment: .firstTextBaseline) {
            Image(systemName: trace.kind.symbol)
                .foregroundStyle(trace.kind.tint)
                .accessibilityLabel(trace.kind.title)
            VStack(alignment: .leading) {
                Text(trace.title.isEmpty ? trace.kind.title : trace.title).lineLimit(3).textSelection(.enabled)
                if showsLog {
                    Text(trace.log).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let timestamp = trace.timestamp {
                Text(timestamp).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        if trace.trace.isEmpty {
            label
        } else {
            DisclosureGroup {
                Text(trace.trace.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            } label: {
                label
            }
        }
    }
}

private extension LogTrace.Kind {
    var title: String {
        switch self {
        case .crash: "Crash"
        case .exception: "Stack trace"
        case .error: "Error"
        case .warning: "Warning"
        }
    }

    var symbol: String {
        switch self {
        case .crash: "xmark.octagon"
        case .exception: "exclamationmark.octagon"
        case .error: "exclamationmark.triangle"
        case .warning: "exclamationmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .crash, .exception: .red
        case .error: .orange
        case .warning: .yellow
        }
    }
}

private extension LogTraceFailure {
    var message: String {
        switch self {
        case .notALogOrZip: "Only a .log file or a .zip of logs can be opened."
        case .unreadable: "The file couldn't be read."
        case .damagedZip: "The zip is damaged or cut short, or stores its logs in a way this app can't read."
        }
    }
}
