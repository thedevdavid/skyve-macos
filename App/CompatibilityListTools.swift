import AppKit
import SkyveCore
import SwiftUI

/// The report list's severity filter. The View menu sorts it.
struct CompatibilityListOptions: View {
    @Binding var filter: CompatibilityListFilter

    var body: some View {
        Menu {
            Picker("Severity", selection: $filter.severity) {
                Text("All").tag(CompatibilitySeverity?.none)
                Divider()
                ForEach(CompatibilitySeverity.allCases.reversed(), id: \.self) { severity in
                    Label(severity.description, systemImage: severity.systemImage).tag(Optional(severity))
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Filter", systemImage: filter.severity == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .help("Show one severity only")
    }
}

extension CompatibilitySortOrder {
    var title: String {
        switch self {
        case .severity: "Severity"
        case .name: "Name"
        case .category: "Category"
        }
    }
}

/// The report's Actions menu, as Skyve's: include, exclude or unsubscribe from the packages of
/// the selected items shown, else of every item shown, and copy their **Workshop ids**. Each
/// change is one edit of the **Current playset**, then applied, or one change to the
/// **Subscription queue**. Then the snoozes, and importing another player's report.
struct CompatibilityActionsMenu: View {
    let model: CompatibilityModel
    let refusal: ReadOnlyReason?
    /// Asks to make a change that leaves packages out, after the player confirms.
    let request: (CompatibilityBulkRequest) -> Void
    /// Asks to reset every snooze, after the player confirms.
    let requestSnoozeReset: () -> Void
    let importReport: () -> Void

    /// The items Snooze All Shown snoozes.
    private var unsnoozed: [CompatibilityItem] {
        model.listing?.items.filter { !$0.isSnoozed && $0.canSnooze } ?? []
    }

    var body: some View {
        let shown = model.listing?.items ?? []
        let selected = model.listing?.selectedItems(model.selection) ?? []
        let items = selected.isEmpty ? shown : selected
        Menu {
            CompatibilityPackageActions(model: model, refusal: refusal, items: items, isSelection: !selected.isEmpty, request: request)
            // Snoozed items stay in the report, below the rest, and don't count toward a
            // package's severity.
            Section("Snoozes") {
                Button("Snooze All Shown", systemImage: "moon.zzz") {
                    let items = unsnoozed
                    Task { await model.setSnoozed(true, for: items) }
                }
                .disabled(unsnoozed.isEmpty)
                Button("Unsnooze All", systemImage: "sun.max") {
                    Task { await model.setSnoozed(false, for: model.report?.items.filter(\.isSnoozed) ?? []) }
                }
                .disabled(model.report?.items.contains(where: \.isSnoozed) != true)
                Button("Reset Snoozes…", systemImage: "arrow.counterclockwise", action: requestSnoozeReset)
            }
            Divider()
            Button("Import Another Player's Report…", systemImage: "square.and.arrow.down", action: importReport)
        } label: {
            Label("Actions", systemImage: "ellipsis")
        }
        .help(refusal.map { "Read-only mode: \($0.message)" } ?? "Act on the packages of the selected items, or of every item shown")
    }
}

/// Include, Exclude, Unsubscribe and Copy Workshop IDs for the packages of `items`, as one
/// section titled with how many packages they are. The toolbar's Actions menu and the list's
/// context menu both show it.
struct CompatibilityPackageActions: View {
    let model: CompatibilityModel
    let refusal: ReadOnlyReason?
    let items: [CompatibilityItem]
    /// Whether `items` are the selected ones, rather than every one shown.
    let isSelection: Bool
    /// Asks to make a change that leaves packages out, after the player confirms.
    let request: (CompatibilityBulkRequest) -> Void

    var body: some View {
        let packages = CompatibilityListing.packages(of: items).count
        let ids = CompatibilityListing.workshopIDs(of: items)
        let scope = "\(packages) \(isSelection ? "Selected" : "Shown") \(packages == 1 ? "Package" : "Packages")"
        let isAllowed = refusal == nil && !model.isPerforming && !items.isEmpty
        Section(scope) {
            Button("Include", systemImage: "checkmark.circle") {
                Task { await model.perform(.include, on: items.map(\.id)) }
            }
            .disabled(!isAllowed)
            Button("Exclude…", systemImage: "xmark.circle") {
                request(CompatibilityBulkRequest(action: .exclude, items: items.map(\.id), packages: packages))
            }
            .disabled(!isAllowed)
            Button("Unsubscribe…", systemImage: "minus.circle") {
                request(CompatibilityBulkRequest(action: .unsubscribe, items: items.map(\.id), packages: packages))
            }
            .disabled(!isAllowed || ids.isEmpty)
            Divider()
            Button("Copy Workshop IDs (\(ids.count))", systemImage: "doc.on.doc") {
                Clipboard.copy(ids.map(\.description))
            }
            .disabled(ids.isEmpty)
        }
    }
}

/// A bulk change that leaves packages out, which the player confirms first.
struct CompatibilityBulkRequest {
    let action: CompatibilityBulkAction
    let items: [CompatibilityItem.ID]
    let packages: Int

    var title: String {
        let count = "\(packages) \(packages == 1 ? "package" : "packages")"
        return switch action {
        case .include: "Include \(count) in the current playset?"
        case .exclude: "Exclude \(count) from the current playset?"
        case .unsubscribe: "Unsubscribe from \(count)?"
        }
    }

    var button: String {
        switch action {
        case .include: "Include"
        case .exclude: "Exclude"
        case .unsubscribe: "Unsubscribe"
        }
    }

    var message: String {
        switch action {
        case .include, .exclude: "The current playset is changed and applied, or applied once the game quits. Required mods are never left out."
        case .unsubscribe: "Each Workshop package is queued to unsubscribe at the next game start. Required mods and local packages stay as they are."
        }
    }
}
