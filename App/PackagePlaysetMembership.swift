import SkyveCore
import SwiftUI

/// Skyve's include in another playset, for the selected **Package**: a menu that ticks each
/// **Playset** holding the whole package (its **Mod** and every **Asset**) and includes or
/// excludes it there, and includes or excludes it in every playset at once. Each control is one
/// core call. A **Required mod** can't be excluded here, as Skyve keeps it included.
struct PackagePlaysetMembership: View {
    let package: Package
    /// Every playset, or `nil` while they are still being read.
    let playsets: Playsets?
    let coexistence: Coexistence?
    @State private var editing: PlaysetEditing

    init(package: Package, playsets: Playsets?, core: Core, coexistence: Coexistence?) {
        self.package = package
        self.playsets = playsets
        self.coexistence = coexistence
        _editing = State(initialValue: PlaysetEditing(core: core))
    }

    var body: some View {
        if let playsets, !playsets.playsets.isEmpty {
            let access = PlaysetWriteAccess(coexistence)
            Menu("Include in Playsets") {
                ForEach(playsets.playsets) { playset in
                    inclusionToggle(in: playset)
                }
                Divider()
                Button("Include in Every Playset") { Task { await setInEveryPlayset(true) } }
                if !package.isRequired {
                    Button("Exclude from Every Playset", role: .destructive) { Task { await setInEveryPlayset(false) } }
                }
            }
            .disabled(!access.isAllowed || editing.isSaving)
            .help(access.reason.map { "Editing is off: \($0)" } ?? "Include or exclude this package in other playsets")
            .alert(
                "Couldn't change the playsets",
                isPresented: Binding(isPresent: $editing.failure),
                presenting: editing.failure
            ) { _ in
                Button("OK") {}
            } message: { failure in
                Text(failure)
            }
        }
    }

    private func inclusionToggle(in playset: Playset) -> some View {
        let inclusion = playset.inclusion(of: package)
        return Toggle(isOn: Binding {
            inclusion == .whole
        } set: { isOn in
            Task { await editing.edit(playset.name, [.setPackageIncluded(package.id, isOn)]) }
        }) {
            Text(inclusion == .partly ? "\(playset.name) (partly)" : playset.name)
        }
        .disabled(package.isRequired && inclusion == .whole)
    }

    private func setInEveryPlayset(_ included: Bool) async {
        let outcome = await editing.perform { (core: Core) async throws(PlaysetEditFailure) in
            try await core.editEveryPlayset([.setPackageIncluded(package.id, included)])
        }
        guard let outcome else { return }
        if case .failure(let failure)? = outcome.apply {
            editing.failure = "Saved, but couldn't apply the current playset: \(failure.message)"
        } else if !outcome.unreadable.isEmpty {
            editing.failure = "These playsets couldn't be read, so they weren't changed: \(outcome.unreadable.formatted())"
        }
    }
}
