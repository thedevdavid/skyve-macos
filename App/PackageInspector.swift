import AppKit
import SkyveCore
import SwiftUI

/// The selected **Package**: its folder, Workshop link and contents.
struct PackageInspector: View {
    let package: Package
    /// What the **Compatibility report** says about it.
    var compatibility: [CompatibilityItem] = []
    /// The **Playsets** with an entry for it, or `nil` while the playsets are still being read.
    var playsets: [Playset]?
    /// Every **Playset**, for including the package in others.
    var allPlaysets: Playsets?
    /// The Workshop updates state, for the **Subscription queue** and its buttons.
    let workshop: WorkshopUpdatesModel
    /// Whether writes are refused now.
    let coexistence: Coexistence?
    @Environment(\.shownPath) private var shownPath
    @Environment(\.openURL) private var openURL
    @Environment(AppRouter.self) private var router

    var body: some View {
        Form {
            Section {
                LabeledContent("Name", value: package.displayName)
                LabeledContent("Source", value: package.source.name)
                if package.isRequired {
                    LabeledContent("Required", value: "Must stay included and enabled")
                }
                LabeledContent("Size") { Text(package.size, format: .byteCount(style: .file)) }
            }

            if !compatibility.isEmpty {
                Section("Compatibility") {
                    ForEach(compatibility) { CompatibilityItemRow(item: $0, showsPackage: false) }
                }
            }

            Section("Playsets") {
                if let playsets, playsets.isEmpty {
                    Text("In no playset").foregroundStyle(.secondary)
                } else if playsets == nil {
                    Text("Reading the playsets…").foregroundStyle(.secondary)
                }
                ForEach(playsets ?? []) { playset in
                    Button {
                        router.showPlayset(named: playset.name)
                    } label: {
                        LabeledContent(playset.name) {
                            if playset.isCurrent { Text("Current") }
                        }
                    }
                    .buttonStyle(.link)
                    .accessibilityLabel(playset.isCurrent ? "\(playset.name), current playset" : playset.name)
                    .accessibilityHint("Shows this playset")
                }
                PackagePlaysetMembership(package: package, playsets: allPlaysets, core: workshop.core, coexistence: coexistence).id(package.id)
            }

            Section("Folder") {
                Text(shownPath(package.folder))
                    .textSelection(.enabled)
                    .font(.callout.monospaced())
                Button("Reveal in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([package.folder])
                }
            }

            if let id = package.workshopID {
                Section("Workshop") {
                    LabeledContent("Workshop id") { Text(id.description).textSelection(.enabled) }
                    if let item = package.workshopItem {
                        LabeledContent("Subscription", value: item.subscription.name)
                    }
                    Button("Open Workshop page", systemImage: "safari") {
                        openURL(workshopPageURL(id))
                    }
                    .help("Opens the item's page in Steam")
                    WorkshopQueueControls(
                        id: id,
                        name: package.displayName,
                        isSubscribed: package.workshopItem?.subscription == .subscribed,
                        isRequired: package.isRequired,
                        workshop: workshop,
                        coexistence: coexistence
                    )
                }
            }

            if let mod = package.mod {
                Section("Mod") {
                    if let state = package.modState {
                        LabeledContent("Enabled", value: state.enabled.name)
                    }
                    LabeledContent("Main DLL", value: mod.mainDLL)
                    if let version = mod.version {
                        LabeledContent("Version", value: version.description)
                    }
                    ForEach(mod.dlls, id: \.relativePath) { dll in
                        // No accessibility modifier on a LabeledContent: with one, an accessibility
                        // client reading the inspector made SwiftUI recurse until the app crashed (#43).
                        LabeledContent {
                            Text(dll.version?.description ?? dll.assemblyName ?? "Not a .NET assembly")
                        } label: {
                            Text(dll.relativePath)
                            if dll.isUserMod { Text("Main mod DLL") }
                        }
                    }
                }
            }

            if !package.assets.isEmpty {
                Section("Assets (\(package.assets.count))") {
                    ForEach(package.assets, id: \.path) { asset in
                        LabeledContent(asset.name) {
                            Text(asset.size, format: .byteCount(style: .file))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
