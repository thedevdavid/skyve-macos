import SkyveCore
import SwiftUI

/// Runs the Playsets section's create, duplicate, rename, delete and edit calls one at a time
/// and keeps the last failure to show. Each control makes exactly one core call, so the core's
/// tests cover what it does. In **Read-only mode** every control is disabled, with the reason.
@Observable
final class PlaysetEditing {
    let core: Core
    private(set) var isSaving = false
    /// The last operation's failure, shown in an alert until dismissed.
    var failure: String?

    init(core: Core) {
        self.core = core
    }

    /// Edits the playset, and returns whether the playset file was saved.
    @discardableResult
    func edit(_ name: String, _ edits: [PlaysetEdit]) async -> Bool {
        let outcome = await perform { (core: Core) async throws(PlaysetEditFailure) in try await core.editPlayset(named: name, edits) }
        if case .failure(let applyFailure)? = outcome?.apply {
            failure = "Saved, but couldn't apply it: \(applyFailure.message)"
        }
        return outcome != nil
    }

    /// Runs one core call and returns what it gave, or `nil` after keeping its failure.
    @discardableResult
    func perform<Value: Sendable>(_ operation: @Sendable (Core) async throws(PlaysetEditFailure) -> Value) async -> Value? {
        isSaving = true
        defer { isSaving = false }
        do throws(PlaysetEditFailure) {
            return try await operation(core)
        } catch {
            failure = error.message
            return nil
        }
    }
}

/// Why the playset controls are disabled: the gate's **Read-only mode** reason, or that the
/// app is still checking. `nil` when writes are allowed.
struct PlaysetWriteAccess {
    let reason: String?

    init(_ coexistence: Coexistence?) {
        reason = switch coexistence {
        case nil: "Checking whether Skyve.exe is running…"
        case let coexistence?: coexistence.readOnlyReason?.message
        }
    }

    var isAllowed: Bool { reason == nil }

    /// The help text of a control that edits the playset: why it is disabled, or what it does.
    func help(otherwise: String) -> String {
        reason.map { "Editing is off: \($0)" } ?? otherwise
    }
}

/// Asks for a playset's name, for New, Duplicate and Rename.
struct PlaysetNameSheet: View {
    let title: String
    let actionTitle: String
    let action: (String) -> Void
    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(title: String, actionTitle: String, initialName: String, action: @escaping (String) -> Void) {
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
        _name = State(initialValue: initialName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                        .onSubmit(submit)
                } header: {
                    Text(title)
                }
            }
            .formStyle(.grouped)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionTitle, action: submit)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationSizing(.form)
    }

    private func submit() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        action(name)
        dismiss()
    }
}
