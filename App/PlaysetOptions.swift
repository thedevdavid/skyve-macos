import AppKit
import SkyveCore
import SwiftUI

/// The DLCs a playset includes, in a table with an Included checkbox each. Excluding a DLC is
/// one edit of the playset.
struct PlaysetDLCsView: View {
    let model: AppModel
    let playset: Playset
    let editing: PlaysetEditing
    let access: PlaysetWriteAccess
    @State private var list: DLCList?
    @State private var optimistic = OptimisticEdits()

    var body: some View {
        Table(choices) {
            TableColumn("Included") { choice in
                Toggle("Include \(name(of: choice))", isOn: includedBinding(choice))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    .disabled(!access.isAllowed || editing.isSaving)
                    .help(access.help(otherwise: "An excluded DLC isn't loaded when this playset is applied"))
            }
            .width(min: 56, ideal: 60, max: 70)
            TableColumn("Name") { choice in
                Text(name(of: choice))
                    .foregroundStyle(choice.isExcluded ? .secondary : .primary)
            }
            TableColumn("App id") { choice in
                Text(String(choice.id)).monospacedDigit().textSelection(.enabled)
            }
            .width(min: 70, ideal: 90)
        }
        .overlay {
            if list == nil {
                ProgressView()
            } else if choices.isEmpty {
                ContentUnavailableView("No DLCs Known Yet", systemImage: "shippingbox")
            }
        }
        .safeAreaBar(edge: .bottom) {
            Text("An excluded DLC isn't loaded when this playset is applied.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .onChange(of: playset) { optimistic.reset() }
        .task(id: model.previewRevision) {
            let fresh = await model.core.dlcs()
            if fresh != list { list = fresh }
        }
    }

    /// Every known DLC, then any excluded id the list doesn't know, once the list is read.
    private var choices: [PlaysetDLCChoice] {
        list?.choices(for: playset) ?? []
    }

    private func name(of choice: PlaysetDLCChoice) -> String {
        choice.dlc?.displayName ?? "Unknown DLC"
    }

    /// The Included checkbox: the playset stores exclusions, so it shows and sets the opposite.
    private func includedBinding(_ choice: PlaysetDLCChoice) -> Binding<Bool> {
        let excluded = optimistic.binding("dlc-\(choice.id)", saved: choice.isExcluded, editing: editing, playsetName: playset.name) {
            .setDLCExcluded(choice.id, $0)
        }
        return Binding { !excluded.wrappedValue } set: { excluded.wrappedValue = !$0 }
    }
}

/// The playset's launch options and Skyve's own flags for it, each change one edit.
struct PlaysetLaunchOptionsView: View {
    let playset: Playset
    let editing: PlaysetEditing
    let access: PlaysetWriteAccess
    @State private var refreshWorkshop = false
    @State private var optimistic = OptimisticEdits()

    var body: some View {
        Form {
            Section {
                flag("Use Cities.exe", \.useCitiesExe)
                flag("Debug Mono", \.debugMono)
                flag("Unity profiler", \.unityProfiler)
                flag("Developer UI", \.developerUI)
            } header: {
                Text("Executable and debugging")
            } footer: {
                Text("Unity profiler and Debug Mono run the game with Unity's development player, imported in Settings, and the next launch with neither puts the normal player back. Debug Mono also turns on the player's Mono debugger, so Rider or VS Code can attach: pick the player from their Unity attach list, since the port changes each launch. The debugger listens on every network interface while the option is on. Wine Skyve can't swap either on a Mac: its own attempt fails safely and leaves a Cities_Loader.sh.Orig backup.")
            }
            Section("Content") {
                flag("No Workshop", \.noWorkshop)
                flag("Reset assets", \.resetAssets)
                flag("No assets", \.noAssets)
                flag("No mods", \.noMods)
                // Kept in the app's own settings, so Read-only mode doesn't lock it.
                Toggle("Refresh Workshop", isOn: Binding {
                    refreshWorkshop
                } set: { isOn in
                    refreshWorkshop = isOn
                    RefreshWorkshopSetting.set(isOn, for: playset.name)
                })
                .accessibilityLabel("Refresh Workshop")
                .help("Adds -refreshWorkshop. Kept in this app, not in the playset file, as Skyve keeps it.")
            }
            Section("Start a game") {
                Group {
                    flag("New asset", \.newAsset)
                    flag("Load asset", \.loadAsset)
                    flag("Start a new game", \.startNewGame)
                    flag("Load a save", \.loadSaveGame)
                    flag("Left-hand traffic", \.leftHandTraffic)
                    textField("Save to load", value: launchOptions.saveToLoad ?? "") { text in
                        setOption(\.saveToLoad, to: text.isEmpty ? nil : text)
                    }
                    textField("Map to load", value: launchOptions.mapToLoad ?? "") { text in
                        setOption(\.mapToLoad, to: text.isEmpty ? nil : text)
                    }
                    textField("Custom arguments", value: launchOptions.customArguments) { text in
                        setOption(\.customArguments, to: text)
                    }
                }
                .disabled(isLocked)
                .help(access.help(otherwise: "Saved in the playset file"))
            }
            Section("Playset") {
                Group {
                    Toggle("Favourite", isOn: binding("favorite", playset.isFavorite) { .setFavorite($0) })
                        .accessibilityLabel("Favourite")
                    PlaysetUsagePicker(playset: playset, editing: editing, choices: usageChoices)
                    LabeledContent("Colour") {
                        HStack {
                            if optimistic.value(Self.colorKey, saved: playset.color) != nil {
                                Button("Clear") { setColor(nil) }
                                    .accessibilityLabel("Clear the colour")
                            }
                            ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
                                .labelsHidden()
                        }
                    }
                    Toggle("Temporary", isOn: binding("temporary", playset.isTemporary) { .setTemporary($0) })
                        .accessibilityLabel("Temporary")
                        .help(access.help(otherwise: "Skyve deletes a temporary playset the next time it starts"))
                }
                .disabled(isLocked)
                .help(access.help(otherwise: "Saved in the playset file"))
            }
        }
        .formStyle(.grouped)
        .onChange(of: playset) { optimistic.reset() }
        .task(id: playset.name) { refreshWorkshop = RefreshWorkshopSetting.playsets.contains(playset.name) }
    }

    /// The controls that write the playset file are locked in Read-only mode and while saving.
    private var isLocked: Bool {
        !access.isAllowed || editing.isSaving
    }

    private var usageChoices: [PlaysetUsage] {
        PlaysetUsage.choices.contains(playset.usage) ? PlaysetUsage.choices : PlaysetUsage.choices + [playset.usage]
    }

    /// The launch options as the controls show them: with any change still saving.
    private var launchOptions: LaunchOptions {
        optimistic.value(Self.launchOptionsKey, saved: playset.launchOptions)
    }

    private static let launchOptionsKey = "launchOptions"

    /// A launch option's checkbox, saved in the playset file, so locked like every edit.
    private func flag(_ title: String, _ option: WritableKeyPath<LaunchOptions, Bool>) -> some View {
        Toggle(title, isOn: Binding {
            launchOptions[keyPath: option]
        } set: { isOn in
            setOption(option, to: isOn)
        })
        .accessibilityLabel(title)
        .disabled(isLocked)
        .help(access.help(otherwise: "Saved in the playset file"))
    }

    /// A text option's field, labelled by the form, which commits on Return or on leaving it.
    private func textField(_ title: String, value: String, commit: @escaping (String) -> Void) -> some View {
        CommittedTextField(title, value: value, commit: commit)
            .accessibilityLabel(title)
    }

    /// Changes one option of the options shown, so a change still saving isn't lost.
    private func setOption<Value>(_ option: WritableKeyPath<LaunchOptions, Value>, to value: Value) {
        var options = launchOptions
        options[keyPath: option] = value
        let name = playset.name
        optimistic.set(Self.launchOptionsKey, to: options) { await editing.edit(name, [.setLaunchOptions(options)]) }
    }

    private func binding<Value: Sendable>(_ key: String, _ saved: Value, edit: @escaping (Value) -> PlaysetEdit) -> Binding<Value> {
        optimistic.binding(key, saved: saved, editing: editing, playsetName: playset.name, edit: edit)
    }

    private var colorBinding: Binding<Color> {
        Binding {
            optimistic.value(Self.colorKey, saved: playset.color).map(Color.init) ?? .gray
        } set: { color in
            guard let picked = PlaysetColor(color) else { return }
            setColor(picked)
        }
    }

    private static let colorKey = "color"

    private func setColor(_ color: PlaysetColor?) {
        let name = playset.name
        optimistic.set(Self.colorKey, to: color) { await editing.edit(name, [.setColor(color)]) }
    }
}

private extension Color {
    init(_ color: PlaysetColor) {
        self.init(red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255)
    }
}

private extension PlaysetColor {
    /// The colour picked, in sRGB bytes, or `nil` when it has no sRGB form.
    init?(_ color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ component: CGFloat) -> UInt8 { UInt8((min(max(component, 0), 1) * 255).rounded()) }
        self.init(red: byte(rgb.redComponent), green: byte(rgb.greenComponent), blue: byte(rgb.blueComponent))
    }
}

/// A text field that commits its text when the player presses Return or leaves the field, and
/// follows the saved value otherwise.
private struct CommittedTextField: View {
    let title: String
    let value: String
    let commit: (String) -> Void
    @State private var text: String
    @FocusState private var isFocused: Bool
    /// The text last committed, so Return and then leaving the field commit it once.
    @State private var committed: String?

    init(_ title: String, value: String, commit: @escaping (String) -> Void) {
        self.title = title
        self.value = value
        self.commit = commit
        _text = State(initialValue: value)
    }

    var body: some View {
        TextField(title, text: $text)
            .focused($isFocused)
            .onSubmit(commitIfChanged)
            .onChange(of: isFocused) { _, focused in if !focused { commitIfChanged() } }
            .onChange(of: value) { _, saved in
                text = saved
                committed = nil
            }
    }

    private func commitIfChanged() {
        guard text != value, text != committed else { return }
        committed = text
        commit(text)
    }
}

extension PlaysetUsage {
    /// The name Skyve's playset settings give the usage.
    var title: String {
        switch self {
        case .notSet: "Not set"
        case .any: "Any"
        case .cityBuilding: "City building"
        case .assetCreation: "Asset creation"
        case .mapCreation: "Map creation"
        case .scenarioMaking: "Scenario making"
        case .themeMaking: "Theme making"
        default: "Other (\(rawValue))"
        }
    }
}
