import SkyveCore
import SwiftUI

/// The dashboard's disk usage as form rows: the game's saves, local addons, the **Workshop
/// folder** and the rest of the **Game data folder**, added up again whenever the library
/// changes.
struct DashboardDiskUsage: View {
    let core: Core
    let library: Library?
    @State private var usage: DiskUsage?

    var body: some View {
        Group {
            if let usage {
                LabeledContent("Saves") { Text(usage.saves, format: .byteCount(style: .file)) }
                LabeledContent("Local addons") { Text(usage.addons, format: .byteCount(style: .file)) }
                LabeledContent("Workshop") { Text(usage.workshop, format: .byteCount(style: .file)) }
                LabeledContent("Other game data") { Text(usage.other, format: .byteCount(style: .file)) }
                LabeledContent("Total") { Text(usage.total, format: .byteCount(style: .file)) }
                    .bold()
            } else {
                ProgressView()
            }
        }
        .task(id: library) {
            guard library != nil else { return }
            let counted = await core.diskUsage()
            if !Task.isCancelled { usage = counted }
        }
    }
}
