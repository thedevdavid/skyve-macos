import SkyveCore
import SwiftUI

/// The toolbar's **Read-only mode** indicator, a quiet status item by the title without the
/// toolbar's glass. It shows only while writes are refused, with the reason in its help text,
/// and opens Settings, where the mode is turned off; while writes are allowed the toolbar shows
/// nothing.
struct ReadOnlyIndicator: View {
    let reason: ReadOnlyReason

    var body: some View {
        SettingsLink {
            Label("Read-only", systemImage: "lock.fill")
                .labelStyle(.titleAndIcon)
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help(reason.message)
        .accessibilityLabel("Read-only: \(reason.message)")
    }
}
