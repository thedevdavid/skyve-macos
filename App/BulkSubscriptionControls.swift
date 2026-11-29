import SkyveCore
import SwiftUI

/// A Workshop package's name as the library has it, else its id.
func workshopName(of id: WorkshopID, title: String? = nil, in library: Library?) -> String {
    if let title, !title.isEmpty { return title }
    return library?.package(workshopID: id)?.mod?.name ?? "Workshop package \(id)"
}

/// Subscribe All and Unsubscribe All for a list of **Workshop ids**: what each would queue, the
/// items it skips and why, and the queue's bytes, before the player confirms.
struct BulkSubscriptionControls: View {
    let ids: [WorkshopID]
    let core: Core
    let revision: Int
    let library: Library?
    let workshop: WorkshopUpdatesModel
    let coexistence: Coexistence?
    @State private var shown: Shown?
    @State private var isChanging = false

    /// A plan for the ids it was made for, with the queue it would write.
    fileprivate struct Shown: Identifiable {
        let id = UUID()
        let ids: [WorkshopID]
        let revision: Int
        let plan: BulkSubscription
        let preview: SubscriptionQueuePreview
    }

    var body: some View {
        HStack {
            Button("Subscribe All…") { show { await core.subscribeAll($0) } }
            Button("Unsubscribe All…") { show { await core.unsubscribeAll($0) } }
            Spacer()
            Text(ids.count == 1 ? "1 Workshop id" : "\(ids.count) Workshop ids")
                .foregroundStyle(.secondary)
        }
        .disabled(ids.isEmpty || isChanging)
        .sheet(item: $shown) { shown in
            NavigationStack {
                Form {
                    // A plan made for other ids, or before the Skyve folder changed, is never confirmed.
                    if shown.ids != ids || shown.revision != revision {
                        Label("The list or the Skyve folder changed since this was worked out. Cancel and ask again.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    BulkSubscriptionPreview(shown: shown, library: library)
                }
                .formStyle(.grouped)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { self.shown = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(shown.plan.change.confirmationTitle) { confirm(shown.plan.change) }
                            .disabled(shown.plan.change.ids.isEmpty || isChanging || coexistence.refusesWrites || shown.ids != ids || shown.revision != revision)
                            .help(coexistence.writeHelp(otherwise: "Changes SubscriptionTransfer.xml, which the Companion mod processes when the game runs"))
                    }
                }
            }
            .presentationSizing(.page)
        }
    }

    private func confirm(_ change: SubscriptionQueueChange) {
        isChanging = true
        Task {
            await workshop.change(change, keepingQueued: true)
            shown = nil
            isChanging = false
        }
    }

    private func show(_ make: @escaping ([WorkshopID]) async -> BulkSubscription) {
        let ids = ids
        let revision = revision
        Task {
            let plan = await make(ids)
            let preview = await core.subscriptionQueuePreview(plan.change, keepingQueued: true)
            shown = Shown(ids: ids, revision: revision, plan: plan, preview: preview)
        }
    }
}

private extension SubscriptionQueueChange {
    var confirmationTitle: String {
        let items = ids.count == 1 ? "1 Item" : "\(ids.count) Items"
        return switch self {
        case .subscribe: "Subscribe to \(items)"
        case .unsubscribe: "Unsubscribe from \(items)"
        }
    }
}

private extension SkipReason {
    var explanation: String {
        switch self {
        case .installed: "Installed already"
        case .queued: "Queued already"
        case .shouldNotBeSubscribed(let problem): problem
        case .required: "A required mod, which stays subscribed"
        }
    }
}

/// What a Subscribe All or Unsubscribe All would queue and skip, and the queue it would write.
private struct BulkSubscriptionPreview: View {
    let shown: BulkSubscriptionControls.Shown
    let library: Library?

    private static let namesShown = 50

    var body: some View {
        let plan = shown.plan
        if plan.withoutSnapshot {
            Section {
                Label("No Compatibility snapshot is imported, so only Steam's details were checked for items that shouldn't be subscribed", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        }
        if !plan.skipped.isEmpty {
            Section("Skips \(plan.skipped.count)") {
                // A long list, such as an assets report's, shows its first names only.
                ForEach(plan.skipped.prefix(Self.namesShown), id: \.self) { skipped in
                    LabeledContent(workshopName(of: skipped.id, in: library), value: skipped.reason.explanation)
                }
                if plan.skipped.count > Self.namesShown {
                    let reasons = Dictionary(grouping: plan.skipped.dropFirst(Self.namesShown), by: \.reason.explanation)
                    ForEach(reasons.keys.sorted(), id: \.self) { reason in
                        LabeledContent("\(reasons[reason]?.count ?? 0) more", value: reason)
                    }
                }
            }
        }
        Section("SubscriptionTransfer.xml") {
            QueueWriteView(write: shown.preview.write)
        }
    }
}

private struct QueueWriteView: View {
    let write: SubscriptionQueueWrite

    var body: some View {
        switch write {
        case .unchanged:
            Text("SubscriptionTransfer.xml would stay as it is")
        case .deleted:
            Text("The queue would be empty, so SubscriptionTransfer.xml would be deleted")
        case .refused(let reason):
            Label("SubscriptionTransfer.xml would be left as it is: \(reason)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        case .rewritten(let data):
            Text(String(decoding: data, as: UTF8.self))
                .font(.body.monospaced())
                .textSelection(.enabled)
        }
    }
}
