#if DEBUG
import AppKit
import SkyveCore
import SwiftUI

/// A Debug-only run that shows each sidebar section in the real window and captures it with
/// `screencapture`, then quits. `tools/screenshots.sh` runs it. The capture needs Screen
/// Recording permission for whatever started the run, such as Terminal.
///
/// Launch arguments:
/// - `-SkyveScreenshots <folder>`: where the PNGs go, with ``UnlabeledControls``' report.
///   Without it the app runs normally.
/// - `-SkyveFixtures <folder>` (``FixtureSetup``): open a fixtures copy, so the screenshots are
///   repeatable. Without it the app opens the live folders, with every write refused.
/// - `-SkyveScreenshotSection <name>`: only this section, by its sidebar title.
///
/// The Playsets section is drawn once per tab of the chosen playset. The run opens its window
/// and becomes the active app, as any launch does.
struct ScreenshotRun: Sendable {
    var output: URL
    /// The one section asked for by its sidebar title, or `nil` for all of them.
    var sectionTitle: String?
    /// The window's content size, in points.
    var windowSize: CGSize

    static let requested: ScreenshotRun? = {
        let defaults = UserDefaults.standard
        guard let output = defaults.string(forKey: "SkyveScreenshots") else { return nil }
        return ScreenshotRun(
            output: URL(filePath: output, directoryHint: .isDirectory),
            sectionTitle: defaults.string(forKey: "SkyveScreenshotSection"),
            windowSize: defaults.string(forKey: "SkyveScreenshotSize").flatMap(Self.size(from:)) ?? CGSize(width: 1530, height: 961)
        )
    }()

    /// A `<width>x<height>` size in points, such as `1000x640`.
    nonisolated private static func size(from text: String) -> CGSize? {
        let parts = text.split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    @MainActor
    func run(model: AppModel, router: AppRouter) async {
        // A run that hangs still quits, with a failure status.
        Task.detached {
            try? await Task.sleep(for: .seconds(120))
            print("screenshot: timed out")
            exit(2)
        }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try await waitUntil("the library was read") { model.library != nil && model.playsets != nil && model.discovery != nil }
            let sections = try sectionsToDraw()
            let window = try await mainWindow()
            let labels = UnlabeledControls()
            window.setContentSize(windowSize)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            for section in sections {
                router.section = section
                // Let the section's own loads finish and the window lay out.
                try await Task.sleep(for: .seconds(2))
                try await capture(window, as: section.rawValue, checking: labels)
                if section == .playsets {
                    try await writePlaysetTabs(router: router, window: window, checking: labels)
                }
            }
            if sectionTitle == nil {
                try await writeSectionStates(model: model, router: router, window: window, checking: labels)
            }
            try labels.write(to: output)
            exit(0)
        } catch {
            print("screenshot: \(error)")
            exit(1)
        }
    }

    private func sectionsToDraw() throws -> [SidebarSection] {
        guard let sectionTitle else { return SidebarSection.allCases }
        guard let section = SidebarSection(rawValue: sectionTitle) else {
            throw ScreenshotError.unknownSection(sectionTitle, known: SidebarSection.allCases.map(\.rawValue))
        }
        return [section]
    }

    @MainActor
    private static var visibleMainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
    }

    @MainActor
    private func mainWindow() async throws -> NSWindow {
        try await waitUntil("the main window opened") { Self.visibleMainWindow != nil }
        guard let window = Self.visibleMainWindow else { throw ScreenshotError.timedOut("the main window opened") }
        return window
    }

    /// The chosen playset's tabs after the first, which the Playsets section's own screenshot
    /// shows.
    @MainActor
    private func writePlaysetTabs(router: AppRouter, window: NSWindow, checking labels: UnlabeledControls) async throws {
        for tab in PlaysetTab.allCases.dropFirst() {
            router.playsetTab = tab
            try await Task.sleep(for: .seconds(2))
            try await capture(window, as: "Playsets \(tab.rawValue)", checking: labels)
        }
        router.playsetTab = .contents
    }

    /// The states a section shows only after the player acts: the Mods section's **Load order**,
    /// and, on the fixtures only, a running **Troubleshooting session**. Its record goes into
    /// the fixtures' own app storage, never the live one.
    @MainActor
    private func writeSectionStates(model: AppModel, router: AppRouter, window: NSWindow, checking labels: UnlabeledControls) async throws {
        router.showsLoadOrder = true
        router.section = .mods
        try await Task.sleep(for: .seconds(2))
        try await capture(window, as: "Mods load order", checking: labels)
        router.showsLoadOrder = false

        guard FixtureSetup.requestedFolder != nil, model.core.troubleshootingSession() == nil else { return }
        router.section = .dashboard
        _ = try? await model.core.startTroubleshooting(.mods)
        router.section = .troubleshooting
        try await Task.sleep(for: .seconds(2))
        try await capture(window, as: "Troubleshooting round", checking: labels)
    }

    /// Captures the window as the screen shows it, glass included, without its shadow, and
    /// checks that each control it shows has a name.
    @MainActor
    private func capture(_ window: NSWindow, as name: String, checking labels: UnlabeledControls) async throws {
        try labels.check(window, in: name)
        let file = output.appending(path: name.replacing(" ", with: "-").lowercased() + ".png")
        let screencapture = Process()
        screencapture.executableURL = URL(filePath: "/usr/sbin/screencapture")
        screencapture.arguments = ["-x", "-o", "-l", String(window.windowNumber), file.path(percentEncoded: false)]
        try screencapture.run()
        while screencapture.isRunning { try await Task.sleep(for: .milliseconds(50)) }
        guard screencapture.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
            throw ScreenshotError.notCaptured(name)
        }
        print("screenshot: \(file.path(percentEncoded: false))")
    }

    @MainActor
    private func waitUntil(_ what: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ScreenshotError.timedOut(what)
    }
}

enum ScreenshotError: Error {
    case timedOut(String)
    /// `screencapture` failed, usually for want of Screen Recording permission.
    case notCaptured(String)
    case unknownSection(String, known: [String])
    /// The accessibility walk read nothing in this section, so it couldn't check it.
    case unreadable(String)
}

#endif
