import SkyveCore
import SwiftUI

/// One Workshop item's place in the **Subscription queue**, and the buttons that change it:
/// Subscribe or Unsubscribe, Take Out of Queue (the same change asked again, which Skyve's
/// queue toggles back out), and Re-download. Once the **Companion mod** has processed the
/// item, it reads as waiting for Steam until Steam has downloaded or removed it.
///
/// The queue buttons write `SubscriptionTransfer.xml`, so while the app is in **Read-only
/// mode** they are disabled and say why. Re-download writes nothing of the game's or Skyve's;
/// it asks Steam, so it stays enabled.
struct WorkshopQueueControls: View {
    let id: WorkshopID
    let name: String
    /// Whether the item is subscribed now, as far as the app can tell. Unsubscribe is offered
    /// for a subscribed item, Subscribe for any other.
    let isSubscribed: Bool
    /// A **Required mod**, such as the **Companion mod**, is never offered Unsubscribe.
    let isRequired: Bool
    let workshop: WorkshopUpdatesModel
    /// Whether writes are refused now. While the app doesn't know yet, they count as refused.
    let coexistence: Coexistence?

    private var queued: QueuedSubscriptionChange? { workshop.queue?.change(of: id) }
    private var processed: QueuedSubscriptionChange? { workshop.queue?.processedChange(of: id) }

    var body: some View {
        if let queued {
            LabeledContent("Queue", value: queued.name)
        } else if let processed {
            LabeledContent("Queue", value: processed.waitingName)
        }
        HStack {
            switch queued {
            case .some(let queued):
                Button("Take Out of Queue") { change(queued.asked([id])) }
                    .accessibilityLabel("Take \(name) out of the Subscription queue")
            case nil where processed != nil:
                EmptyView()
            case nil where isSubscribed && isRequired:
                EmptyView()
            case nil where isSubscribed:
                Button("Unsubscribe") { change(.unsubscribe([id])) }
                    .accessibilityLabel("Unsubscribe from \(name) at next game start")
            case nil:
                Button("Subscribe") { change(.subscribe([id])) }
                    .accessibilityLabel("Subscribe to \(name) at next game start")
            }
        }
        .disabled(coexistence.refusesWrites)
        .help(coexistence.writeHelp(otherwise: "Changes SubscriptionTransfer.xml, which the Companion mod processes when the game runs"))
        Button("Re-download") {
            Task { await workshop.run(WorkshopSteamCommand.redownload([id])) }
        }
        .accessibilityLabel("Re-download \(name)")
        .help("Asks Steam to download the item again")
        if let failure = workshop.queueFailure, failure.ids.contains(id) {
            Label(failure.message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func change(_ change: SubscriptionQueueChange) {
        Task { await workshop.change(change) }
    }
}

extension Coexistence? {
    /// Whether a control that writes is disabled: in **Read-only mode**, or while the app
    /// doesn't know yet whether Skyve.exe runs.
    var refusesWrites: Bool { self?.readOnlyReason != nil || self == nil }

    /// The help text of a control that writes: why it is disabled, or what it does.
    func writeHelp(otherwise: String) -> String {
        switch self {
        case nil: "Checking whether Skyve.exe is running…"
        case let coexistence?: coexistence.readOnlyReason.map { "Read-only mode: \($0.message)" } ?? otherwise
        }
    }
}

extension QueuedSubscriptionChange {
    var name: String {
        switch self {
        case .subscribes: "Subscribes at next game start"
        case .unsubscribes: "Unsubscribes at next game start"
        }
    }

    /// Once the **Companion mod** has processed it.
    var waitingName: String {
        switch self {
        case .subscribes: "Subscribed in game, waiting for Steam's download"
        case .unsubscribes: "Unsubscribed in game, waiting for Steam to remove it"
        }
    }

    /// The queue change that asks for this again, which takes the items back out.
    func asked(_ ids: [WorkshopID]) -> SubscriptionQueueChange {
        switch self {
        case .subscribes: .subscribe(ids)
        case .unsubscribes: .unsubscribe(ids)
        }
    }
}
