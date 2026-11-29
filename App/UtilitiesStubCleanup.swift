import SkyveCore
import SwiftUI

/// Skyve's Cleanup button: a stub run of the game, then the leftover Workshop folders move to
/// the Trash and the missing items download again.
struct StubCleanupSection: View {
    let model: AppModel
    @State private var isConfirming = false

    private var cleanup: StubCleanupModel { .shared(for: model.core) }

    var body: some View {
        Section {
            LabeledContent {
                if cleanup.isWaiting {
                    Button("Stop Waiting") { cleanup.cancel() }
                } else {
                    Button("Clean Up…") { isConfirming = true }
                        .disabled(model.coexistence.refusesWrites || model.coexistence?.processes.isGameRunning == true)
                        .help(model.coexistence.writeHelp(otherwise: "Starts the game briefly, then cleans up as Skyve does"))
                        .confirmationDialog("Start the game for a cleanup?", isPresented: $isConfirming) {
                            Button("Start the Game") { Task { await cleanup.start(following: model) } }
                        } message: {
                            Text(PackageCleanupSetting.DisablePackageCleanup.isOn
                                ? "The game starts briefly. Package cleanup is off in Settings, so no folder moves to the Trash; subscribed items with no folder download again."
                                : "The game starts briefly. Once it has quit, the folders of items no longer subscribed move to the Trash, and subscribed items with no folder download again.")
                        }
                }
            } label: {
                Text("Skyve's cleanup")
                Text("Starts the game with -stub, so the Companion mod lists the subscribed items. Then the folders of items no longer subscribed move to the Trash, and subscribed items with no folder download again.")
            }
            switch cleanup.state {
            case .idle:
                EmptyView()
            case .waiting:
                ProgressView("Waiting for the Companion mod's list and for the game to quit…")
            case .finished(let outcome):
                if let moved = outcome.cleanup?.moved {
                    Label("Moved \(moved.count) to the Trash", systemImage: "trash")
                }
                ForEach(outcome.cleanup?.failed ?? [], id: \.item) { item in
                    Label("Left \(item.item.lastPathComponent): \(item.reason)", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Label(outcome.missingDownloads.isEmpty
                    ? "No subscribed item is missing its folder"
                    : "Asked Steam to download \(outcome.missingDownloads.count) missing items", systemImage: "arrow.down.circle")
            case .stopped(let reason):
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
    }
}
