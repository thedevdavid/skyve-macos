import SkyveCore
import SwiftUI

/// Skyve's prompt for a playset's missing items: the Workshop items its missing entries name
/// that aren't installed, with Subscribe to them through the **Subscription queue**, as Skyve's
/// Subscribe All does: the items the **Compatibility report** says shouldn't be subscribed, and
/// those queued already, are left out and named. Local entries have no Workshop id, so they are
/// only counted.
struct PlaysetMissingSubscribe: View {
    let playset: Playset
    let model: AppModel
    @State private var plan: BulkSubscription?
    @State private var isChanging = false
    @State private var failure: String?

    var body: some View {
        if let library = model.library {
            let ids = playset.missingWorkshopIDs(in: library)
            let local = playset.missingLocalEntryCount
            if !ids.isEmpty || local > 0 {
                LabeledContent {
                    if !ids.isEmpty {
                        Button("Subscribe to Missing…") {
                            failure = nil
                            isChanging = true
                            Task {
                                let made = await model.core.subscribeAll(ids)
                                isChanging = false
                                if made.change.ids.isEmpty {
                                    failure = "Nothing to subscribe to: " + made.skipped.map { workshopName(of: $0.id, in: library) }.formatted() + " are queued already or shouldn't be subscribed."
                                } else {
                                    plan = made
                                }
                            }
                        }
                        .disabled(model.coexistence.refusesWrites || isChanging)
                        .help(model.coexistence.writeHelp(otherwise: "Adds them to SubscriptionTransfer.xml, which the Companion mod processes when the game runs"))
                    }
                } label: {
                    Label(summary(ids: ids.count, local: local), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                .confirmationDialog(
                    plan.map { "Subscribe to \($0.change.ids.count == 1 ? "1 item" : "\($0.change.ids.count) items")?" } ?? "",
                    isPresented: Binding(isPresent: $plan),
                    presenting: plan
                ) { plan in
                    Button("Subscribe") {
                            isChanging = true
                            Task {
                                let workshop = WorkshopUpdatesModel.shared(for: model.core)
                                await workshop.change(plan.change, keepingQueued: true)
                                failure = workshop.queueFailure.map { "Not queued: \($0.message)" }
                                isChanging = false
                            }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { plan in
                    Text(message(for: plan, in: library))
                }
                if let failure {
                    Label(failure, systemImage: "info.circle").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func summary(ids: Int, local: Int) -> String {
        var parts: [String] = []
        if ids > 0 { parts.append(ids == 1 ? "1 Workshop item isn't installed" : "\(ids) Workshop items aren't installed") }
        if local > 0 { parts.append(local == 1 ? "1 local item is missing" : "\(local) local items are missing") }
        return parts.joined(separator: "; ")
    }

    private func message(for plan: BulkSubscription, in library: Library) -> String {
        var lines = ["They subscribe when the game next starts, and Steam starts downloading them now."]
        if !plan.skipped.isEmpty {
            lines.append("Left out: " + plan.skipped.map { workshopName(of: $0.id, in: library) }.formatted() + ".")
        }
        return lines.joined(separator: " ")
    }
}
