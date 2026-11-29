import SwiftUI

/// A table row's name with its marks, labelled for VoiceOver: a **Required mod**'s lock in the
/// Mods and Assets tables, and a playset entry no installed package has the path of.
struct RowName: View {
    let name: String
    var isRequired = false
    var isMissing = false

    var body: some View {
        HStack {
            Text(name)
            if isRequired {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .help("Required mod")
            }
            if isMissing {
                Image(systemName: "questionmark.folder")
                    .foregroundStyle(.orange)
                    .help("Not installed")
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName)
    }

    private var accessibilityName: String {
        switch (isRequired, isMissing) {
        case (true, true): "\(name), required, not installed"
        case (true, false): "\(name), required"
        case (false, true): "\(name), not installed"
        case (false, false): name
        }
    }
}
