import SkyveCore
import SwiftUI

/// Whether the player has closed the first-run sheet with Done. It is kept in the settings, so
/// Reset All Settings shows the sheet again. A launch argument `-FirstRunCompleted NO` shows
/// it for one run whatever the setting says; Done still closes it.
enum FirstRunSetting: OnOffSetting {
    /// The `UserDefaults` key the app stores it under.
    static let key = "FirstRunCompleted"
}

extension View {
    /// Shows the first-run sheet over the window until the player closes it, except in a
    /// screenshot run.
    func firstRunSheet(model: AppModel) -> some View {
        modifier(FirstRunPresenter(model: model))
    }
}

private struct FirstRunPresenter: ViewModifier {
    let model: AppModel
    @AppStorage(FirstRunSetting.key) private var isCompleted = false
    /// Done was clicked in this run, which a launch argument's value can't hide.
    @State private var isClosed = false

    func body(content: Content) -> some View {
        content.sheet(isPresented: isPresented) {
            FirstRunSheet(model: model) {
                isCompleted = true
                isClosed = true
                WhatsNewSetting.recordRunningVersion()
            }
                .interactiveDismissDisabled()
        }
    }

    /// Only Done closes the sheet, so the player sees what it reports.
    private var isPresented: Binding<Bool> {
        .constant(!isCompleted && !isClosed && !Self.isScreenshotRun)
    }

    private static var isScreenshotRun: Bool {
        #if DEBUG
        ScreenshotRun.requested != nil
        #else
        false
        #endif
    }
}

/// The first-run sheet, as Skyve's first-time setup: the folders the app found, what it
/// copied from Wine Skyve, and anything the old Load Order Tool left. It reports what the app
/// already did at its start and changes nothing itself; Settings and Re-import change it.
private struct FirstRunSheet: View {
    let model: AppModel
    let done: () -> Void
    /// Read once the library is there, not on every redraw.
    @State private var leftovers: LoadOrderToolLeftovers?
    /// Wine Skyve's AdvancedIncludeEnable, `nil` inside when no bottle has it.
    @State private var wineSkyveKeepsApart: Bool??

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("skyve-macos works with the same files as Skyve, so Wine Skyve keeps working alongside it. Check what it found.")
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Welcome to skyve-macos").font(.title2.weight(.semibold))
                }
                Section("Folders") {
                    if let discovery = model.discovery {
                        DiscoverySection(discovery: discovery)
                    } else {
                        ProgressView()
                    }
                    SettingsLink { Text("Choose Other Folders in Settings…") }
                }
                Section("From Wine Skyve") {
                    WineSkyveImport(compatibility: model.compatibility)
                    if let wineSkyveKeepsApart {
                        IncludedEnabledOrigin(wineSkyveKeepsApart: wineSkyveKeepsApart)
                    }
                }
                if let leftovers, let library = model.library {
                    LoadOrderToolSection(leftovers: leftovers, library: library)
                }
            }
            .formStyle(.grouped)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                }
            }
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 480, idealHeight: 600)
        // Both read files, so they run off the main actor.
        .task {
            let core = model.core
            wineSkyveKeepsApart = .some(await Task.detached { core.wineSkyveKeepsIncludedAndEnabledApart() }.value)
        }
        .task(id: model.library == nil) {
            guard let library = model.library else { return }
            let core = model.core
            leftovers = await Task.detached { core.loadOrderToolLeftovers(in: library) }.value
        }
    }
}

/// The **Compatibility snapshot** the app imported at its start, with Re-import.
private struct WineSkyveImport: View {
    let compatibility: CompatibilityModel
    @Environment(\.shownDate) private var shownDate

    var body: some View {
        switch compatibility.snapshot {
        case .imported(let snapshot):
            LabeledContent("Compatibility snapshot", value: "\(snapshot.packageCount) items from the \(snapshot.bottle) bottle, imported \(snapshot.importedAt.formatted(shownDate.style))")
        case .notImported:
            LabeledContent("Compatibility snapshot", value: compatibility.catalogues.isEmpty ? "No Wine Skyve catalogue found" : "Not imported")
        case .unreadable(let message):
            LabeledContent("Compatibility snapshot", value: message)
        }
        if !compatibility.catalogues.isEmpty {
            Button("Import Again") { Task { await compatibility.reimport() } }
        }
    }
}

/// The app's Included-and-Enabled setting, against Wine Skyve's: the first start copies it.
private struct IncludedEnabledOrigin: View {
    let wineSkyveKeepsApart: Bool?
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false

    var body: some View {
        LabeledContent("Included and Enabled", value: keepsApart ? "Kept apart" : "Enabled exactly when included")
        Text(origin + " Change it in Settings.")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private var origin: String {
        switch wineSkyveKeepsApart {
        case nil: "No Wine Skyve setting found, so Skyve's default."
        case keepsApart?: "The same as Wine Skyve's setting."
        default: "Wine Skyve's setting differs."
        }
    }
}

/// What the old Load Order Tool left, which Skyve migrates at its first start and this app
/// doesn't.
private struct LoadOrderToolSection: View {
    let leftovers: LoadOrderToolLeftovers
    let library: Library

    var body: some View {
        if !leftovers.isEmpty {
            Section("Load Order Tool") {
                Label("The old Load Order Tool's settings are still here", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                if leftovers.folder != nil {
                    Text("Its LoadOrderTwo folder is in the game data folder.")
                }
                if !leftovers.markedPackages.isEmpty {
                    Text("It marked \(leftovers.markedPackages.count) packages as excluded: \(leftovers.markedPackages.compactMap { library.package($0)?.displayName }.formatted(.list(type: .and))).")
                }
                Text("This app doesn't carry them over. Wine Skyve migrates them only on its own first start; otherwise exclude those mods here by hand and remove the markers.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
