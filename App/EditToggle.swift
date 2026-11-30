import SwiftUI

/// A table cell's checkbox whose change is a playset edit, labelled for VoiceOver only.
struct EditToggle: View {
    let label: String
    let isOn: Bool
    let isDisabled: Bool
    let help: String
    let change: (Bool) -> Void

    var body: some View {
        Toggle(label, isOn: Binding { isOn } set: { change($0) })
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(isDisabled)
            .help(help)
    }
}
