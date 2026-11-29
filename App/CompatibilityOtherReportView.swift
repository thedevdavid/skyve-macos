import SkyveCore
import SwiftUI

/// Another player's **Compatibility report**, read from their file and only shown: it
/// describes their game, so it has no actions and no snoozes.
struct CompatibilityOtherReportView: View {
    let report: ImportedCompatibilityReport
    /// Why the last report chosen couldn't be read, when the player chose another.
    let problem: String?
    let close: () -> Void

    var body: some View {
        List {
            Section {
                LabeledContent("Read from \(report.fileName)") {
                    Text("It describes that player's mods and assets, not yours, so nothing here can be applied or snoozed, and your own report is unchanged. \(report.packages.count) \(report.packages.count == 1 ? "package" : "packages") in the report.")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Button("Back to Your Report", systemImage: "chevron.backward", action: close)
            } header: {
                Label("Another player's report", systemImage: "person.crop.circle.badge.questionmark")
            }
            let listed = report.listedItems
            if listed.isEmpty {
                ContentUnavailableView(
                    "No problems in this report",
                    systemImage: "checkmark.shield",
                    description: Text("Nothing in it is above Info.")
                )
            }
            ForEach(CompatibilitySeverity.allCases.reversed(), id: \.self) { severity in
                let items = listed.filter { $0.severity == severity }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { item in OtherReportRow(item: item) }
                    } header: {
                        Label("\(severity.description) (\(items.count))", systemImage: severity.systemImage)
                            .foregroundStyle(severity.color)
                    }
                }
            }
        }
    }
}

/// One problem in another player's report, with what their Skyve suggested.
private struct OtherReportRow: View {
    let item: ImportedReportItem

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: item.severity.systemImage)
                    .foregroundStyle(item.severity.color)
                    .accessibilityLabel(item.severity.description)
                Text(item.packageName).font(.headline)
                Text(item.category.rawValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(item.message)
            if let note = item.note {
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            if !item.related.isEmpty {
                Text(item.related.map(\.displayName).formatted(.list(type: .and)))
                    .font(.callout)
            }
            if let suggestion = item.suggestion {
                Text("Suggested action: \(suggestion)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
