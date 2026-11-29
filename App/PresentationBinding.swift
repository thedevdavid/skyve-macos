import SwiftUI

extension Binding where Value == Bool {
    /// Whether `item` holds a value, for an alert or confirmation dialog that presents it.
    /// Dismissing it sets `item` back to `nil`.
    init<Item: Sendable>(isPresent item: Binding<Item?>) {
        self.init {
            item.wrappedValue != nil
        } set: { isPresented in
            if !isPresented { item.wrappedValue = nil }
        }
    }
}
