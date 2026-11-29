import Foundation
import SwiftUI

/// How a view shows a date to the player, from Skyve's ShowDatesRelatively setting (on by
/// default, as in Skyve): "2 days ago", or the date and time. Views read it from the
/// environment and format with its ``style``, as `Text(date, format: shownDate.style)`. The
/// text is worked out when the view draws, never on a timer.
struct ShownDate: Equatable {
    /// The `UserDefaults` key Settings stores the setting under.
    static let key = "ShowDatesRelatively"

    var isRelative = true

    var style: Style { Style(isRelative: isRelative) }

    /// The format style of a shown date.
    struct Style: FormatStyle {
        let isRelative: Bool

        func format(_ value: Date) -> String {
            isRelative ? value.formatted(.relative(presentation: .named)) : value.formatted(date: .abbreviated, time: .shortened)
        }
    }
}

extension EnvironmentValues {
    @Entry var shownDate = ShownDate()
}
