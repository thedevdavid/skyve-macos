#if DEBUG
import AppKit
import ApplicationServices

/// Debug only: the screenshot run's check that every control a player can reach has a name.
/// After each section is shown it walks the main window's accessibility tree and keeps each
/// switch, checkbox, radio button and button whose accessibility label and title are both
/// empty. `tools/screenshots.sh` fails when the report it writes isn't empty.
///
/// The walk asks the app's own process through the accessibility API, as VoiceOver would, and
/// AppKit answers it on the calling thread, so it runs on the main thread. That needs no
/// permission, since the app only reads itself. AppKit's in-process `accessibilityChildren()`
/// isn't enough: SwiftUI answers it with empty nodes until an accessibility client asks.
@MainActor
final class UnlabeledControls {
    static let reportName = "unlabeled-controls.txt"

    /// One line per control without a name: the section, the role and the frame in the
    /// window, from its top left.
    private(set) var lines: [String] = []

    /// Walks `window` as it shows `section`. Throws when the walk reads no name or value
    /// outside the toolbar, so a tree the walk can't read fails the run rather than passing it.
    /// A section may have no controls, as Cupertino's doesn't, but it always shows some text.
    func check(_ window: NSWindow, in section: String) throws {
        // The accessibility API's frames start at the main screen's top left.
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let frame = CGRect(x: window.frame.minX, y: screenHeight - window.frame.maxY, width: window.frame.width, height: window.frame.height)
        let walk = Walk(pid: getpid(), windowFrame: frame)
        print("screenshot: \(walk.controls) controls and \(walk.named) named elements in \(section)")
        guard walk.named > 0 else { throw ScreenshotError.unreadable(section) }
        lines += walk.unlabeled.map { "\(section)\t\($0)" }
    }

    func write(to folder: URL) throws {
        let text = lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
        try text.write(to: folder.appending(path: Self.reportName), atomically: true, encoding: .utf8)
    }
}

/// One walk of the window at `windowFrame` on the screen, through the accessibility
/// API.
@MainActor
private struct Walk {
    private static let roles: Set<String> = [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole]
    /// The subroles of a toggle, the only ones checked: any other subrole is AppKit's own
    /// control, such as a window's close button, a toolbar button or a scroll bar's arrow.
    private static let toggleSubroles: Set<String> = [kAXSwitchSubrole, kAXToggleSubrole]

    /// The controls of the checked roles that were reached outside the toolbar, whose buttons
    /// are in every section.
    private(set) var controls = 0
    /// The elements outside the toolbar with a label, title or value: anything SwiftUI drew.
    private(set) var named = 0
    /// Each control without a label or title: its role and frame in the window.
    private(set) var unlabeled: [String] = []

    init(pid: pid_t, windowFrame: CGRect) {
        let app = AXUIElementCreateApplication(pid)
        let windows = Self.value(of: kAXWindowsAttribute, in: app) as? [AXUIElement] ?? []
        guard let window = windows.first(where: { window in
            Self.position(of: window) == windowFrame.origin && Self.size(of: window) == windowFrame.size
        }) else { return }
        let origin = windowFrame.origin
        var pending = [(element: window, inToolbar: false)]
        var visited = 0
        while let (element, inToolbar) = pending.popLast(), visited < 50_000 {
            visited += 1
            let role = Self.value(of: kAXRoleAttribute, in: element) as? String
            let children = Self.value(of: kAXChildrenAttribute, in: element) as? [AXUIElement] ?? []
            pending += children.map { ($0, inToolbar || role == kAXToolbarRole) }
            let label = Self.value(of: kAXDescriptionAttribute, in: element) as? String ?? ""
            let title = Self.value(of: kAXTitleAttribute, in: element) as? String ?? ""
            let value = Self.value(of: kAXValueAttribute, in: element) as? String ?? ""
            if !inToolbar, !(label.isEmpty && title.isEmpty && value.isEmpty) { named += 1 }
            guard let role, Self.roles.contains(role) else { continue }
            let subrole = Self.value(of: kAXSubroleAttribute, in: element) as? String
            if let subrole, !Self.toggleSubroles.contains(subrole) { continue }
            if !inToolbar { controls += 1 }
            guard label.isEmpty, title.isEmpty else { continue }
            let position = Self.position(of: element) ?? .zero
            let size = Self.size(of: element) ?? .zero
            let frame = "(\(Int(position.x - origin.x)), \(Int(position.y - origin.y)), \(Int(size.width))×\(Int(size.height)))"
            unlabeled.append([role, subrole].compactMap(\.self).joined(separator: " ") + "\t" + frame)
        }
    }

    private static func value(of attribute: String, in element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    /// The element's top left on the screen, from the top of the main screen.
    private static func position(of element: AXUIElement) -> CGPoint? {
        var point = CGPoint.zero
        guard let value = value(of: kAXPositionAttribute, in: element), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) else { return nil }
        return point
    }

    private static func size(of element: AXUIElement) -> CGSize? {
        var size = CGSize.zero
        guard let value = value(of: kAXSizeAttribute, in: element), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) else { return nil }
        return size
    }
}
#endif
