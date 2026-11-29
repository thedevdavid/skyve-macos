import Foundation
import SkyveCore
import SwiftUI

/// How a view shows a path to the player: the core's ``Roots/shownPath(of:)`` for the roots
/// the app opened. Views call it as `shownPath(url)`.
struct ShownPath: Equatable {
    var roots: Roots?

    func callAsFunction(_ url: URL) -> String {
        roots?.shownPath(of: url) ?? url.path(percentEncoded: false)
    }
}

extension EnvironmentValues {
    @Entry var shownPath = ShownPath()
}
