import SkyveCore
import SwiftUI

/// The dashboard as one grouped form, as System Settings lays out a pane: the notification
/// centre, the **Current playset** and the favourite playsets with whether the game or Skyve.exe
/// is running, a summary of the **Compatibility report**, the library counts, disk usage and the
/// install paths, each its own section.
struct DashboardView: View {
    let model: AppModel
    @Environment(NotificationCentre.self) private var notifications

    var body: some View {
        Form {
            DashboardNotifications(centre: notifications, library: model.library)
            Section("Playsets") {
                if let playsets = model.playsets {
                    DashboardPlaysets(playsets: playsets, isGameRunning: model.coexistence?.processes.isGameRunning ?? false)
                } else {
                    ProgressView()
                }
            }
            Section("Status") {
                if let coexistence = model.coexistence {
                    LabeledContent("Game", value: coexistence.processes.isGameRunning ? "Running" : "Not running")
                    LabeledContent("Skyve.exe", value: coexistence.processes.isSkyveRunning ? "Running" : "Not running")
                    LabeledContent("Read-only mode", value: coexistence.readOnlyReason?.message ?? "Off")
                } else {
                    ProgressView()
                }
            }
            if let report = model.compatibility.report, let library = model.library {
                DashboardCompatibility(report: report, library: library)
            } else {
                Section("Compatibility") { ProgressView() }
            }
            Section("Library") {
                if let library = model.library {
                    LabeledContent("Packages") { Text(library.packages.count, format: .number) }
                    LabeledContent("Mods") { Text(library.packages.count { $0.mod != nil }, format: .number) }
                    LabeledContent("Assets") { Text(library.packages.reduce(0) { $0 + $1.assets.count }, format: .number) }
                    if library.workshopRecord == nil {
                        Label("Steam's Workshop record could not be read", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } else {
                    ProgressView()
                }
            }
            Section("Disk usage") {
                DashboardDiskUsage(core: model.core, library: model.library)
            }
            Section("Install") {
                if let discovery = model.discovery {
                    DiscoverySection(discovery: discovery)
                } else {
                    ProgressView()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Dashboard")
    }
}
