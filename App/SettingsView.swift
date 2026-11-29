import AppKit
import SkyveCore
import SwiftUI
import UniformTypeIdentifiers

/// The Settings window, one pane per tab: General (**Read-only mode**, how dates and links
/// show, and resetting every setting), Folders, Packages (whether **Included** and **Enabled**
/// stay apart, the game's changes are overridden, a mod's assets follow it, the
/// **Compatibility report** and Workshop package cleanup) and Development (the development
/// player for the Unity profiler and Debug Mono).
struct SettingsView: View {
    let core: Core
    // Held here as well as in their panes, so the core follows them while any pane shows.
    @AppStorage(ReadOnlyModeSetting.key) private var readOnlyMode = false
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                GeneralSettings()
            }
            Tab("Folders", systemImage: "folder") {
                FolderSettings(roots: core.roots)
            }
            Tab("Packages", systemImage: "shippingbox") {
                PackageSettings()
            }
            Tab("Development", systemImage: "hammer") {
                DevelopmentPlayerSettings(core: core)
            }
        }
        .frame(width: 560)
        .onChange(of: readOnlyMode) { _, readOnly in
            core.setWritePolicy(ReadOnlyModeSetting.policy(readOnly: readOnly))
        }
        .onChange(of: keepsApart) { _, apart in
            core.setEnabledFollowsIncluded(!apart)
        }
    }
}

extension View {
    /// A Settings pane: a grouped form at the height its tab needs.
    fileprivate func settingsPane(height: CGFloat) -> some View {
        formStyle(.grouped)
            .frame(height: height)
    }
}

/// **Read-only mode**, how dates and links show, and resetting every setting.
private struct GeneralSettings: View {
    @AppStorage(ReadOnlyModeSetting.key) private var readOnlyMode = false
    @AppStorage(OpenLinksInBrowserSetting.key) private var opensLinksInBrowser = false
    @AppStorage(ShownDate.key) private var showsDatesRelatively = true

    var body: some View {
        Form {
            Section("Writing") {
                Toggle(isOn: $readOnlyMode) {
                    Text("Read-only mode")
                    Text("Refuses every change to the game's and Skyve's files: applying playsets, editing them, the subscription queue and cleanup. The app still shows what each would change.")
                }
            }
            Section("Display") {
                Toggle(isOn: $showsDatesRelatively) {
                    Text("Show dates relatively")
                    Text(showsDatesRelatively ? "Dates show as \"2 days ago\", as in Skyve by default." : "Dates show as the date and time.")
                }
                Toggle(isOn: $opensLinksInBrowser) {
                    Text("Open Workshop and store pages in the browser")
                    Text("Off, Workshop and store pages open in Steam, as in Skyve by default. Steam's own commands, such as downloads, always go to Steam.")
                }
            }
            ResetSettings()
        }
        .settingsPane(height: 400)
    }
}

/// Whether **Included** and **Enabled** stay apart, the game's changes are overridden and a
/// mod's assets follow it, then the **Compatibility report** and Workshop package cleanup.
private struct PackageSettings: View {
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false
    @AppStorage(OverrideGameChangesSetting.key) private var overridesGameChanges = false
    @AppStorage(LinkModAssetsSetting.key) private var linksModAssets = true

    var body: some View {
        Form {
            Section("Mods") {
                Toggle(isOn: $keepsApart) {
                    Text("Keep Included and Enabled apart")
                    Text(keepsApartDetail)
                }
                Toggle(isOn: $overridesGameChanges) {
                    Text("Override the game's changes")
                    Text("When the game switches mods on or off, such as in its Content Manager, the app switches them back to the Current playset's once the game has quit, as applying it would: a mod the playset doesn't list is switched off. Off, the game's changes are kept.")
                }
                Toggle(isOn: $linksModAssets) {
                    Text("Link a mod's assets to it")
                    Text("Including or excluding a mod in the Mods list does the same to the assets in its package, which some mods need, and the Assets list hides those assets so they aren't excluded by mistake, as in Skyve by default.")
                }
            }
            CompatibilitySettings()
            PackageCleanupSettings()
        }
        .settingsPane(height: 660)
    }

    private var keepsApartDetail: String {
        if keepsApart {
            "A mod can be included but switched off, as in Skyve with its advanced include/enable setting on."
        } else if overridesGameChanges {
            "A mod is switched on exactly when it is included, as in Skyve by default: every mod is matched before a launch, and an included mod switched off in the game is excluded when the app starts."
        } else {
            "A mod is switched on exactly when it is included, as in Skyve by default: every mod is matched before a launch, and an included mod switched off in the game is excluded after the game quits and when the app starts."
        }
    }
}

/// The game install, **Game data folder** and Steam folders the app uses, each found by
/// discovery or chosen here, as in Skyve's folder settings. A choice takes effect when the app
/// starts again.
private struct FolderSettings: View {
    let roots: Roots
    @AppStorage(FolderOverrideSetting.gameInstall.rawValue) private var gameInstall = ""
    @AppStorage(FolderOverrideSetting.gameData.rawValue) private var gameData = ""
    @AppStorage(FolderOverrideSetting.steam.rawValue) private var steam = ""
    @Environment(\.shownPath) private var shownPath

    var body: some View {
        Form {
            Section {
                FolderRow(title: "Game", inUse: roots.gameInstall, choice: $gameInstall, message: "Choose the Cities_Skylines folder in steamapps/common. Its Workshop folder is the one beside it.")
                FolderRow(title: "Game data", inUse: roots.gameData, choice: $gameData, message: "Choose the game's Cities_Skylines folder in Colossal Order, where userGameState.cgs and the Skyve folder are.")
                FolderRow(title: "Steam", inUse: roots.steam, choice: $steam, message: "Choose Steam's folder in Application Support.")
                LabeledContent("Workshop", value: shownPath(roots.workshop))
            } footer: {
                if FolderOverrideSetting.overrides != AppSetup.current.folderOverrides {
                    HStack {
                        Label("The new folders are used once the app opens again.", systemImage: "arrow.clockwise")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Relaunch Now") { AppRelaunch.relaunch() }
                    }
                }
            }
        }
        .settingsPane(height: 300)
    }
}

private struct FolderRow: View {
    let title: String
    let inUse: URL
    @Binding var choice: String
    let message: String
    @State private var isChoosing = false
    @Environment(\.shownPath) private var shownPath

    var body: some View {
        LabeledContent(title) {
            HStack {
                Text(choice.isEmpty ? shownPath(inUse) : shownPath(URL(filePath: choice, directoryHint: .isDirectory)))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(choice.isEmpty ? "Found by the app" : "Chosen in Settings")
                Button("Choose…") { isChoosing = true }
                if !choice.isEmpty {
                    Button("Reset") { choice = "" }
                        .help("Use the folder the app finds")
                }
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            choice = url.path(percentEncoded: false)
        }
        .fileDialogMessage(message)
        .fileDialogDefaultDirectory(inUse)
    }
}

/// Puts every setting back as it is on a first start, the folders included, then opens the app
/// again. Skyve resets its user settings and its folder settings separately; here one reset
/// does both. Sparkle's update settings, the app's stored records (such as a **Pending apply**
/// or the **Compatibility snapshot**), the playsets and the game's files stay.
private struct ResetSettings: View {
    @State private var isConfirming = false

    var body: some View {
        Section {
            Button("Reset All Settings…", role: .destructive) { isConfirming = true }
                .confirmationDialog("Reset all settings?", isPresented: $isConfirming) {
                    Button("Reset and Relaunch", role: .destructive) { reset() }
                } message: {
                    Text("Every setting goes back to its first-start value, the folders included, and the app opens again. Read-only mode turns off, so the app writes again, and Included and Enabled follow Wine Skyve's setting again. Update settings, playsets, the game's files and the app's stored records are kept.")
                }
        }
    }

    private func reset() {
        let defaults = UserDefaults.standard
        if let domain = Bundle.main.bundleIdentifier, let settings = defaults.persistentDomain(forName: domain) {
            // Sparkle keeps its own settings under `SU` keys; they aren't the app's.
            defaults.setPersistentDomain(settings.filter { $0.key.hasPrefix("SU") }, forName: domain)
        }
        AppRelaunch.relaunch()
    }
}

/// The Unity profiler and Debug Mono launch options' development player: whether one is
/// imported, and the import from the player's own Unity 5.6.7f1. The core checks the build and
/// stores the copy, off the main actor.
private struct DevelopmentPlayerSettings: View {
    let core: Core
    @State private var imported: Bool?
    @State private var isChoosing = false
    @State private var isImporting = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Development player") {
                    switch imported {
                    case true?: Text("Imported")
                    case false?: Text("Not imported")
                    case nil: ProgressView().controlSize(.small)
                    }
                }
                LabeledContent("Unity 5.6.7f1") {
                    Button("Import…") { isChoosing = true }
                        .disabled(isImporting)
                }
            } header: {
                Text("Unity profiler and Debug Mono")
            } footer: {
                Text(failure ?? "The Unity profiler and Debug Mono launch options run the game with Unity's development player, which the profiler and a Mono debugger connect to. Choose a Unity 5.6.7f1 (e80cc3114ac1) install: its player must match the game's exactly. Unity's files never ship with this app.")
                    .foregroundStyle(failure == nil ? .secondary : Color.red)
            }
        }
        .settingsPane(height: 280)
        .task { imported = await core.unityDevelopmentPlayerImported() }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.applicationBundle, .folder]) { result in
            guard case .success(let url) = result else { return }
            importPlayer(from: url)
        }
        .fileDialogMessage("Choose Unity.app from Unity 5.6.7f1")
    }

    private func importPlayer(from unity: URL) {
        isImporting = true
        Task {
            do throws(DevelopmentPlayerFailure) {
                try await core.importUnityDevelopmentPlayer(fromUnity: unity)
                failure = nil
            } catch {
                failure = error.message
            }
            imported = await core.unityDevelopmentPlayerImported()
            isImporting = false
        }
    }
}
