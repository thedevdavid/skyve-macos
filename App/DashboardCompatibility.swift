import SkyveCore
import SwiftUI

/// The dashboard's summary of the **Compatibility report** as a form section, as Skyve's: how
/// many mods and assets have problems, each a link to its section, and one row per severity
/// found, a link to the report.
struct DashboardCompatibility: View {
    let report: CompatibilityReport
    let library: Library
    @Environment(AppRouter.self) private var router

    var body: some View {
        let summary = report.summary(in: library)
        Section {
            if summary.hasProblems {
                link("Mods with problems", count: summary.modsWithProblems, to: .mods)
                link("Assets with problems", count: summary.assetsWithProblems, to: .assets)
            } else {
                Label("No problems found", systemImage: "checkmark.shield")
                    .foregroundStyle(.green)
            }
            ForEach(CompatibilitySeverity.allCases.reversed(), id: \.self) { severity in
                let count = summary.itemCount(of: severity)
                if count > 0 {
                    Button { router.show(.compatibility) } label: {
                        LabeledContent {
                            Text(count, format: .number)
                        } label: {
                            Label(severity.description, systemImage: severity.systemImage)
                                .foregroundStyle(severity.color)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Show the compatibility report")
                }
            }
        } header: {
            Text("Compatibility")
        } footer: {
            VStack(alignment: .trailing) {
                if report.snapshot == nil {
                    Text("No compatibility snapshot is imported, so only Steam's data is checked.")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button("Show Compatibility Report") { router.show(.compatibility) }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder
    private func link(_ title: String, count: Int, to section: SidebarSection) -> some View {
        if count > 0 {
            Button { router.show(section) } label: {
                LabeledContent(title) { Text(count, format: .number) }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show the \(section.rawValue) section")
        }
    }
}
