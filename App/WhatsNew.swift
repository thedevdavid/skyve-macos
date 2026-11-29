import Foundation
import SwiftUI

/// The release notes of the running version, from `ReleaseNotes.json` in the app's bundle,
/// as Skyve shows its changelog after an update.
struct ReleaseNotes: Decodable, Equatable {
    var version: String
    var notes: [String]

    /// The entry for the running version, `nil` when the file has none.
    static let current: ReleaseNotes? = {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let all = try? JSONDecoder().decode([ReleaseNotes].self, from: data) else { return nil }
        return all.first { $0.version == runningVersion }
    }()

    static var runningVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// Whether the app was built within the last week, as Skyve keeps its update notice in
    /// the notification centre for a week after its own build.
    static var isRecentBuild: Bool {
        guard let executable = Bundle.main.executableURL,
              let built = try? executable.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return false }
        return built > Date.now.addingTimeInterval(-7 * 24 * 3600)
    }
}

/// Opens What's New once after the app is updated, as Skyve opens its changelog when its
/// version changes. The version last seen is kept in the settings under Skyve's name for it.
/// Closing the first-run sheet records it too, so neither a new install nor Reset All Settings
/// opens What's New. It is checked when the main window first shows, so a start without the
/// window, such as `-noWindow`, waits until the player opens it.
enum WhatsNewSetting {
    /// The `UserDefaults` key the version last seen is stored under.
    static let key = "LastVersionNotification"
    /// The What's New window's id.
    static let windowID = "whats-new"

    /// Records the running version as seen, when the first-run sheet closes.
    static func recordRunningVersion() {
        UserDefaults.standard.set(ReleaseNotes.runningVersion, forKey: key)
    }

    /// Records the running version and returns whether What's New should open: the version
    /// changed, the first-run sheet is done, and there are notes for it.
    static func takeVersionChange() -> Bool {
        let defaults = UserDefaults.standard
        let last = defaults.string(forKey: key)
        defaults.set(ReleaseNotes.runningVersion, forKey: key)
        return last != ReleaseNotes.runningVersion && FirstRunSetting.isOn && ReleaseNotes.current != nil
    }
}

extension View {
    /// Opens What's New once after an update.
    func whatsNewAfterUpdate() -> some View {
        modifier(WhatsNewAfterUpdate())
    }
}

private struct WhatsNewAfterUpdate: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            #if DEBUG
            if ScreenshotRun.requested != nil { return }
            #endif
            if WhatsNewSetting.takeVersionChange() { openWindow(id: WhatsNewSetting.windowID) }
        }
    }
}

/// "What's New in skyve-macos" in the Help menu.
struct WhatsNewCommands: Commands {
    var body: some Commands {
        CommandGroup(before: .help) {
            WhatsNewButton()
        }
    }
}

private struct WhatsNewButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("What's New in skyve-macos") { openWindow(id: WhatsNewSetting.windowID) }
            .disabled(ReleaseNotes.current == nil)
    }
}

/// The running version's release notes, as a grouped form.
struct WhatsNewView: View {
    var body: some View {
        Form {
            Section("What's new in \(ReleaseNotes.runningVersion)") {
                if let notes = ReleaseNotes.current {
                    ForEach(notes.notes, id: \.self) { note in
                        Label(note, systemImage: "sparkles")
                    }
                } else {
                    Text("No release notes for this version.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 360)
    }
}
