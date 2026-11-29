import Foundation
import Observation
import SkyveCore
import SwiftUI

/// The values a playset's controls show while their edits save, as React's `useOptimistic`
/// does: a control shows the value it was set to at once; a failed edit drops it, so the control
/// goes back to the saved value; and once the playset is read again, ``reset()`` drops them all,
/// since the playset then holds the saved values.
@Observable @MainActor
final class OptimisticEdits {
    private struct Entry {
        let value: any Sendable
        /// Which change set it, so an earlier change's failure doesn't drop a later one.
        let change: UUID
    }

    private var entries: [AnyHashable: Entry] = [:]

    /// The value a control shows: the one it was set to while that is saving, else `saved`.
    func value<Value>(_ key: AnyHashable, saved: Value) -> Value {
        guard let entry = entries[key], let value = entry.value as? Value else { return saved }
        return value
    }

    /// Shows `value` under `key` at once and runs `save`, which says whether it saved. A save
    /// that fails puts the saved value back.
    func set<Value: Sendable>(_ key: AnyHashable, to value: Value, saving save: @escaping () async -> Bool) {
        let change = UUID()
        entries[key] = Entry(value: value, change: change)
        Task {
            if await !save(), entries[key]?.change == change {
                entries[key] = nil
            }
        }
    }

    /// Drops every value shown, once the saved ones are read again.
    func reset() {
        entries = [:]
    }

    /// A control's binding whose change is one edit of the playset named `playsetName`: it shows
    /// the new value at once, and the saved one again if the edit fails.
    func binding<Value: Sendable>(
        _ key: AnyHashable,
        saved: Value,
        editing: PlaysetEditing,
        playsetName: String,
        edit: @escaping (Value) -> PlaysetEdit
    ) -> Binding<Value> {
        Binding {
            self.value(key, saved: saved)
        } set: { newValue in
            self.set(key, to: newValue) { await editing.edit(playsetName, [edit(newValue)]) }
        }
    }
}
