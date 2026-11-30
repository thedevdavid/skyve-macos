import SkyveCore
import SwiftUI

/// One **Playset**: a contents pane with Included and Enabled toggles, editable DLCs and launch
/// options, and an **Apply preview** pane, which holds the Apply button. The window's title and
/// subtitle name the playset, a segmented control above the pane chooses it, and a status bar
/// below it shows the core's **Pending apply**, or that there is none. Every edit is one
/// core call; in **Read-only mode** every control is disabled and shows the gate's reason.
struct PlaysetDetail: View {
    @Environment(\.shownDate) private var shownDate
    let model: AppModel
    let playset: Playset
    let editing: PlaysetEditing
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        VStack {
            Picker("Pane", selection: $router.playsetTab) {
                ForEach(PlaysetTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Show the playset's contents, DLCs, launch options, Loading Screen Mod settings or Apply preview")
            .scenePadding([.horizontal, .top])
            pane(router.playsetTab, access: PlaysetWriteAccess(model.coexistence))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(playset.name)
        .navigationSubtitle(subtitle)
        .safeAreaBar(edge: .bottom) { statusBar }
    }

    @ViewBuilder
    private func pane(_ tab: PlaysetTab, access: PlaysetWriteAccess) -> some View {
        switch tab {
        case .contents:
            if let library = model.library {
                PlaysetContentsView(
                    playset: playset,
                    library: library,
                    editing: editing,
                    access: access
                )
            } else {
                ProgressView("Matching against the library…")
            }
        case .dlcs:
            PlaysetDLCsView(model: model, playset: playset, editing: editing, access: access)
        case .launchOptions:
            PlaysetLaunchOptionsView(playset: playset, editing: editing, access: access)
        case .loadingScreenMod:
            PlaysetLoadingScreenModView(playset: playset, editing: editing, access: access)
        case .applyPreview:
            ApplyPreviewView(model: model, playset: playset)
        }
    }

    private var subtitle: String {
        let kind = playset.isCurrent ? "Current playset · " : playset.isTemporary ? "Skyve's unsaved temporary playset · " : ""
        let favourite = playset.isFavorite ? "Favourite · " : ""
        return "\(kind)\(favourite)\(playset.modCount) mods, \(playset.assetCount) assets · last used \(playset.lastUsed.formatted(shownDate.style))"
    }

    /// A link's held **Make current** request, the **Pending apply**, and what an edit of the
    /// **Current playset** does, as a window's status bar shows them.
    private var statusBar: some View {
        VStack(alignment: .leading) {
            MakeCurrentNote(playset: playset)
            Text(playset.isCurrent
                ? "\(model.pendingApply.summary). Edits to the current playset are applied to the game's files, or wait while the game runs."
                : model.pendingApply.summary)
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .scenePadding(.minimum)
    }
}
/// The playset's mods and assets, each matched to what is installed, then the installed ones it
/// leaves out, each with an Included toggle and mods with an Enabled toggle.
private struct PlaysetContentsView: View {
    let playset: Playset
    let library: Library
    let editing: PlaysetEditing
    let access: PlaysetWriteAccess
    /// Whether **Included** and **Enabled** stay apart; otherwise there is no Enabled column.
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false
    @State private var modSortOrder = [KeyPathComparator(\PlaysetContents.ModEntry.includedSortKey), KeyPathComparator(\PlaysetContents.ModEntry.name, comparator: .localizedStandard)]
    @State private var assetSortOrder = [KeyPathComparator(\PlaysetContents.AssetEntry.includedSortKey), KeyPathComparator(\PlaysetContents.AssetEntry.name, comparator: .localizedStandard)]
    /// The playset matched against the library, then sorted: worked out when the playset, the
    /// library or an order changes, not while drawing.
    @State private var mods: [PlaysetContents.ModEntry] = []
    @State private var assets: [PlaysetContents.AssetEntry] = []

    var body: some View {
        VSplitView {
            Table(mods, sortOrder: $modSortOrder) {
                TableColumn("Included", value: \.includedSortKey) { entry in
                    EditToggle(label: "Include \(entry.name)", isOn: entry.isIncluded, edit: { _ in entry.includedEdit(keepingEnabledApart: keepsApart) }, run: run)
                        .disabled(!access.isAllowed || entry.includedEdit(keepingEnabledApart: keepsApart) == nil)
                        .help(access.help(otherwise: "Whether the playset includes it"))
                }
                .width(min: 56, ideal: 60)
                TableColumn("Mod (\(mods.count { $0.isIncluded }) of \(mods.count))", value: \.name, comparator: .localizedStandard) { entry in
                    RowName(name: entry.name, isMissing: entry.isMissing)
                        .foregroundStyle(entry.isIncluded ? .primary : .secondary)
                }
                if keepsApart {
                    TableColumn("Enabled", value: \.enabledSortKey) { entry in
                        EditToggle(label: "Enable \(entry.name)", isOn: entry.isEnabled, edit: { isOn in entry.package.map { .setModEnabled($0, isOn) } }, run: run)
                            .disabled(!access.isAllowed || !entry.isIncluded || entry.package == nil)
                            .help(access.help(otherwise: "Whether the game loads it"))
                    }
                    .width(min: 56, ideal: 60)
                }
                TableColumn("Workshop id", value: \.workshopSortKey) { Text($0.workshopID.map(String.init) ?? "Local").monospacedDigit() }
                    .width(min: 80, ideal: 100)
                TableColumn("Path", value: \.path)
            }
            .frame(minHeight: 120)
            Table(assets, sortOrder: $assetSortOrder) {
                TableColumn("Included", value: \.includedSortKey) { entry in
                    EditToggle(label: "Include \(entry.name)", isOn: entry.isIncluded, edit: { _ in entry.includedEdit }, run: run)
                        .disabled(!access.isAllowed)
                        .help(access.help(otherwise: "Whether the playset includes it"))
                }
                .width(min: 56, ideal: 60)
                TableColumn("Asset (\(assets.count { $0.isIncluded }) of \(assets.count))", value: \.name, comparator: .localizedStandard) { entry in
                    RowName(name: entry.name, isMissing: entry.isMissing)
                        .foregroundStyle(entry.isIncluded ? .primary : .secondary)
                }
                TableColumn("Package", value: \.packageName, comparator: .localizedStandard)
                TableColumn("Workshop id", value: \.workshopSortKey) { Text($0.workshopID.map(String.init) ?? "Local").monospacedDigit() }
                    .width(min: 80, ideal: 100)
                TableColumn("Path", value: \.path)
            }
            .frame(minHeight: 120)
        }
        .disabled(editing.isSaving)
        .onChange(of: ContentsInput(playset: playset, library: library), initial: true) { match() }
        .onChange(of: modSortOrder) { mods.sort(using: modSortOrder) }
        .onChange(of: assetSortOrder) { assets.sort(using: assetSortOrder) }
    }

    private struct ContentsInput: Equatable {
        let playset: Playset
        let library: Library
    }

    private func match() {
        let contents = PlaysetContents(playset, in: library).withInstalledLeftOut(of: playset, in: library)
        mods = contents.mods.sorted(using: modSortOrder)
        assets = contents.assets.sorted(using: assetSortOrder)
    }

    private func run(_ edit: PlaysetEdit) {
        Task { await editing.edit(playset.name, [edit]) }
    }
}

/// A table cell's checkbox whose change is one playset edit.
private struct EditToggle: View {
    let label: String
    let isOn: Bool
    let edit: (Bool) -> PlaysetEdit?
    let run: (PlaysetEdit) -> Void

    var body: some View {
        Toggle(label, isOn: Binding { isOn } set: { newValue in
            if let edit = edit(newValue) { run(edit) }
        })
        .labelsHidden()
        .toggleStyle(.checkbox)
    }
}

/// Says when a link or option asked to make this playset current (**Make current**): the
/// request is held until the player applies it, and a launch from the app applies it first.
private struct MakeCurrentNote: View {
    let playset: Playset
    @Environment(AppRouter.self) private var router

    var body: some View {
        if Playsets.isSamePlayset(router.makeCurrentRequest, playset.name), !playset.isCurrent {
            Label("A link asked to make this playset current. Apply it from its Apply preview, or launch from the app to apply it first.",
                  systemImage: "clock")
                .foregroundStyle(.orange)
        }
    }
}

/// The panes of ``PlaysetDetail``, by their titles. ``AppRouter/playsetTab`` holds the one
/// shown, so a link or the screenshot run can choose it.
enum PlaysetTab: String, CaseIterable {
    case contents = "Contents"
    case dlcs = "DLCs"
    case launchOptions = "Launch options"
    case loadingScreenMod = "Loading Screen Mod"
    case applyPreview = "Apply preview"
}
