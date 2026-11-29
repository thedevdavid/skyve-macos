import Foundation
import SwiftUI

/// Whether the **Compatibility report** treats the items a package only works better with like
/// the items it needs, as Skyve's TreatOptionalAsRequired setting does. Off by default, as in
/// Skyve: optional items are then reported only when their suggestion asks for it.
enum TreatOptionalAsRequiredSetting: OnOffSetting {
    /// The `UserDefaults` key Settings stores it under.
    static let key = "TreatOptionalAsRequired"
}

/// The Settings section for the **Compatibility report**.
struct CompatibilitySettings: View {
    @AppStorage(TreatOptionalAsRequiredSetting.key) private var treatsOptionalAsRequired = false

    var body: some View {
        Section("Compatibility") {
            Toggle(isOn: $treatsOptionalAsRequired) {
                Text("Treat optional items as required")
                Text("Items a mod only works better with are reported as missing, like the items it needs, with a suggestion to include them.")
            }
        }
    }
}
