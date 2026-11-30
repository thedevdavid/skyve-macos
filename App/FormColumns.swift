import SwiftUI

/// Two grouped forms side by side in one scroll view when the pane is wide enough, stacked
/// below ``twoColumnWidth``. Each form takes the height of its sections and doesn't scroll
/// itself, so the pane scrolls as one. The forms keep their identity as the layout switches,
/// so the sections' state and tasks carry on.
struct FormColumns<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing
    @State private var isWide = false

    /// The pane width from which the sections lay out in two columns: two grouped forms at
    /// their narrowest readable width.
    private static var twoColumnWidth: CGFloat { 900 }

    var body: some View {
        let twoColumnWidth = Self.twoColumnWidth
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        ScrollView {
            layout {
                column { leading }
                column { trailing }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= twoColumnWidth } action: { isWide = $0 }
    }

    private func column(@ViewBuilder _ sections: () -> some View) -> some View {
        Form(content: sections)
            .formStyle(.grouped)
            .scrollDisabled(true)
    }
}
