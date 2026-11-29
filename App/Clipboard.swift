import AppKit

/// The general pasteboard, written the one way the app writes it: cleared first, then given
/// its new contents.
enum Clipboard {
    /// Puts `lines` on the clipboard, one per line; leaves it alone when there are none.
    static func copy(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    /// What `.copyable` gives ⌘C for `lines`: one string, one line each, so a paste gets every
    /// line; nothing when there are none, which leaves Copy disabled.
    static func payload(_ lines: [String]) -> [String] {
        lines.isEmpty ? [] : [lines.joined(separator: "\n")]
    }

    /// Puts a file on the clipboard, to paste into a message or a Finder folder.
    static func copy(file: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([file as NSURL])
    }

    /// The clipboard's text, or an empty string when it has none.
    static var text: String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }
}
