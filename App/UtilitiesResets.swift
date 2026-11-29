import SkyveCore
import SwiftUI

/// Skyve's reset buttons: the **Compatibility snapshot** imported again, the **Snoozes**
/// cleared, and each cache moved to the Trash, so whoever wrote it builds it again.
struct ResetsSection: View {
    @Environment(\.shownDate) private var shownDate
    let compatibility: CompatibilityModel
    let caches: [CacheFile]
    let trash: TrashButton.Context
    /// Reads the local records again once Steam's item details are gone.
    let afterSteamDetailsReset: () async -> Void
    @State private var isImporting = false
    @State private var confirmsSnoozeReset = false

    var body: some View {
        Section {
            LabeledContent {
                Button("Import Again") {
                    isImporting = true
                    Task {
                        await compatibility.reimport()
                        isImporting = false
                    }
                }
                .disabled(isImporting)
            } label: {
                Text("Compatibility snapshot")
                Text(snapshotDetail)
            }
            if let problem = compatibility.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            LabeledContent {
                Button("Reset Snoozes…") { confirmsSnoozeReset = true }
                    .confirmationDialog("Reset every snooze?", isPresented: $confirmsSnoozeReset) {
                        Button("Reset Snoozes", role: .destructive) { Task { await compatibility.resetSnoozes() } }
                    } message: {
                        Text("Every snoozed item counts again, those snoozed in Wine Skyve included.")
                    }
            } label: {
                Text("Snoozes")
                Text("Snoozed Compatibility report items count again. An empty list is kept, so the snoozes imported from Wine Skyve don't come back.")
            }
            if let problem = compatibility.actionProblem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(caches) { cache in
                LabeledContent {
                    HStack {
                        Text(cache.size, format: .byteCount(style: .file))
                            .foregroundStyle(.secondary)
                        if cache.owner != .wineSkyve {
                            TrashButton(title: "Move to Trash", items: [cache.url], context: context(for: cache))
                        }
                    }
                } label: {
                    Text(cache.owner.title(of: cache.url))
                    Text(cache.owner.detail)
                }
            }
        } header: {
            Text("Resets")
        } footer: {
            Text("The snapshot and the snoozes are the app's own records, so Read-only mode doesn't stop their resets. A cache moves to the Trash.")
        }
    }

    private var snapshotDetail: String {
        switch compatibility.snapshot {
        case .imported(let snapshot):
            "Imported \(snapshot.importedAt.formatted(shownDate.style)). Importing again replaces it with Wine Skyve's current catalogue."
        case .notImported:
            "Not imported. Importing copies Wine Skyve's catalogue from its bottle."
        case .unreadable:
            "The stored snapshot can't be read. Importing again replaces it."
        }
    }

    /// After Steam's item details move to the Trash, the Workshop and Compatibility sections
    /// read the records again, so they stop showing the old copy.
    private func context(for cache: CacheFile) -> TrashButton.Context {
        guard cache.owner == .app else { return trash }
        return TrashButton.Context(coexistence: trash.coexistence, isMoving: trash.isMoving) { items in
            await trash.move(items)
            await afterSteamDetailsReset()
        }
    }
}

extension CacheOwner {
    func title(of url: URL) -> String {
        switch self {
        case .companionMod: "Asset names (\(url.lastPathComponent))"
        case .app: "Steam's item details (\(url.lastPathComponent))"
        case .wineSkyve: url.lastPathComponent
        }
    }

    var detail: String {
        switch self {
        case .companionMod: "The Companion mod writes it again at the next game start"
        case .app: "This app fetches it again from Steam on the next refresh"
        case .wineSkyve: "Wine Skyve's own, in its bottle. Only Wine Skyve resets it"
        }
    }
}
