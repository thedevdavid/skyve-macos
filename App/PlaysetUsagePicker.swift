import SkyveCore
import SwiftUI

/// The playset's usage picker. Picking a usage the playset's included packages don't all suit,
/// by the **Compatibility snapshot**, first asks to exclude them, as Skyve does; excluding
/// them and setting the usage is one edit. Cancel leaves the playset as it was.
struct PlaysetUsagePicker: View {
    let playset: Playset
    let editing: PlaysetEditing
    let choices: [PlaysetUsage]
    @State private var request: UnsuitedRequest?
    /// The usage picked while it is checked and saved.
    @State private var optimistic = OptimisticEdits()

    var body: some View {
        Picker("Usage", selection: Binding {
            optimistic.value(Self.usageKey, saved: playset.usage)
        } set: { usage in
            optimistic.set(Self.usageKey, to: usage) { await pick(usage) }
        }) {
            ForEach(choices, id: \.self) { Text($0.title).tag($0) }
        }
        .onChange(of: playset) { optimistic.reset() }
        .confirmationDialog(
            "Exclude the packages that don't suit \(request?.usage.title ?? "")?",
            isPresented: Binding(isPresent: $request),
            presenting: request
        ) { request in
            Button("Exclude and Set Usage") {
                Task { await editing.edit(playset.name, request.packages.map { .setPackageIncluded($0.id, false) } + [.setUsage(request.usage)]) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { request in
            Text("The Compatibility snapshot says these don't suit it: \(request.packages.map(\.displayName).sorted().formatted()).")
        }
    }

    private static let usageKey = "usage"

    /// Sets the usage, or asks first about the packages that don't suit it. Returns whether the
    /// usage was saved; until the player confirms, the picker shows the saved usage again.
    private func pick(_ usage: PlaysetUsage) async -> Bool {
        guard usage != playset.usage, request == nil else { return false }
        let unsuited = await editing.core.packagesUnsuited(for: usage, inPlaysetNamed: playset.name)
        guard unsuited.isEmpty else {
            request = UnsuitedRequest(usage: usage, packages: unsuited)
            return false
        }
        return await editing.edit(playset.name, [.setUsage(usage)])
    }
}

private struct UnsuitedRequest {
    var usage: PlaysetUsage
    var packages: [Package]
}
