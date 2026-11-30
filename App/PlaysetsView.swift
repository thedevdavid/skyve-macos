import AppKit
import SkyveCore
import SwiftUI
import UniformTypeIdentifiers

/// Every **Playset**, with the **Current playset** marked, and the selected one's contents and
/// **Apply preview**. The toolbar creates and imports playsets; a playset's context menu and the
/// File menu duplicate, rename, export and delete it; the View menu sorts the list; and a
/// playset file or Skyve log zip dropped on the list is imported. In **Read-only mode** the
/// controls that write are disabled and show the gate's reason. Export saves a copy of a
/// playset anywhere outside the game's and Skyve's folders, so it works in Read-only mode too.
struct PlaysetsView: View {
    let model: AppModel
    @Environment(AppRouter.self) private var router
    @State private var editing: PlaysetEditing
    @State private var nameRequest: NameRequest?
    @State private var deleteRequest: String?
    /// The name a rename gave, when it differs from the one typed.
    @State private var renamedTo: String?
    @State private var suggestedName = ""
    @State private var isChoosingImport = false
    @State private var combineRequest: CombineRequest?
    /// Load Order Mod playsets Skyve would convert, by name.
    @State private var loadOrderModPlaysets: [String] = []
    @AppStorage("PlaysetListOrder") private var order: PlaysetOrder = .lastUsed
    @State private var search = ""

    init(model: AppModel) {
        self.model = model
        _editing = State(initialValue: PlaysetEditing(core: model.core))
    }

    var body: some View {
        alerts(on: dialogs(on: content))
    }

    /// The list and the chosen playset, with what the toolbar, the menu bar and the import open.
    private var content: some View {
        Group {
            if let playsets = model.playsets {
                HSplitView {
                    PlaysetList(
                        playsets: playsets,
                        listed: playsets.listed(in: order, matching: search),
                        selection: selection(in: playsets),
                        canEdit: canEdit,
                        actions: listActions,
                        loadOrderModPlaysets: loadOrderModPlaysets,
                        convertLoadOrderModPlaysets: { Task { await convertLoadOrderModPlaysets() } },
                        useTemporaryPlayset: { Task { await useTemporaryPlayset() } }
                    )
                        .frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
                        .dropDestination(for: URL.self, isEnabled: canEdit) { urls, _ in
                            importDropped(urls)
                        }
                    detail(in: playsets)
                        .layoutPriority(1)
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
                .toolbar { actions }
                .sectionCommands(commands(in: playsets))
                .onSectionCommand { perform($0, in: playsets) }
            } else {
                ProgressView("Reading playsets…")
                    .navigationTitle("Playsets")
            }
        }
        .searchable(text: $search, prompt: "Search playsets")
        .task(id: model.playsets) {
            suggestedName = await model.core.suggestedPlaysetName()
            loadOrderModPlaysets = await model.core.loadOrderModPlaysetsToConvert()
        }
        .fileImporter(isPresented: $isChoosingImport, allowedContentTypes: Self.importTypes) { result in
            switch result {
            case .success(let file): Task { await importPlayset(from: file) }
            case .failure(let error): editing.failure = error.localizedDescription
            }
        }
        .sheet(item: $nameRequest) { request in
            PlaysetNameSheet(title: request.title, actionTitle: request.actionTitle, initialName: request.initialName(suggested: suggestedName)) { name in
                Task { await run(request, name: name) }
            }
        }
    }

    /// The confirmations of Delete and of Merge and Exclude.
    private func dialogs(on content: some View) -> some View {
        content
            .confirmationDialog(
                "Delete \(deleteRequest ?? "")?",
                isPresented: Binding(isPresent: $deleteRequest),
                presenting: deleteRequest
            ) { name in
                Button("Move to Trash", role: .destructive) {
                    Task { await editing.perform { (core: Core) async throws(PlaysetEditFailure) in try await core.deletePlayset(named: name, trash: AppSetup.current.trash) } }
                }
            } message: { name in
                Text(model.playsets?.playset(named: name)?.isCurrent == true
                    ? "The playset file and CurrentPlayset are moved to the Trash, from where they can be put back. The temporary playset takes over: no playset is current, and the game's files stay as they are."
                    : "The playset file is moved to the Trash, from where it can be put back.")
            }
            .confirmationDialog(
                combineRequest?.title ?? "",
                isPresented: Binding(isPresent: $combineRequest),
                presenting: combineRequest
            ) { request in
                Button(request.actionTitle, role: request.kind == .exclude ? .destructive : nil) {
                    guard model.playsets?.playset(named: request.current)?.isCurrent == true else {
                        editing.failure = "The current playset changed, so nothing was merged or excluded."
                        return
                    }
                    Task { await editing.edit(request.current, [request.edit]) }
                }
            } message: { request in
                Text(request.message)
            }
    }

    /// The alerts of a rename that changed the name typed, and of a change that failed.
    private func alerts(on content: some View) -> some View {
        content
            .alert(
                "Renamed to \(renamedTo ?? "")",
                isPresented: Binding(isPresent: $renamedTo)
            ) {
                Button("OK") {}
            } message: {
                Text(#"A playset's name can't hold \ / : ? < > |, so they were taken out, and " and * became ' and a space, as Skyve does."#)
            }
            .alert(
                "Couldn't change the playset",
                isPresented: Binding(isPresent: $editing.failure),
                presenting: editing.failure
            ) { _ in
                Button("OK") {}
            } message: { failure in
                Text(failure)
            }
    }

    /// New and Import. What acts on one playset is in its context menu and the File menu, and
    /// the order is in the View menu.
    @ToolbarContentBuilder
    private var actions: some ToolbarContent {
        let help = PlaysetWriteAccess(model.coexistence).reason.map { "Editing is off: \($0)" }
        ToolbarItemGroup {
            Menu("New Playset", systemImage: "plus") {
                Button("Empty Playset") { nameRequest = .new(.empty) }
                Button("From the Game's Files") { nameRequest = .new(.gameSideFiles) }
            } primaryAction: {
                nameRequest = .new(.empty)
            }
            .labelStyle(.titleAndIcon)
            .help(help ?? "New empty playset; hold the button for one from what the game loads now")
            .disabled(!canEdit)
            Button("Import Playset…", systemImage: "square.and.arrow.down") { isChoosingImport = true }
                .labelStyle(.titleAndIcon)
                .help(help ?? "Import a playset file, or the playset in a Skyve log zip")
                .disabled(!canEdit)
        }
    }

    /// What the list's context menu and the File menu do to one playset.
    private var listActions: PlaysetListActions {
        PlaysetListActions(
            duplicate: { nameRequest = .duplicate($0) },
            rename: { nameRequest = .rename($0) },
            export: { name in Task { await export(name) } },
            delete: { deleteRequest = $0 },
            combine: { combineRequest = $0 },
            canExport: !editing.isSaving
        )
    }

    /// The menu bar commands the section can carry out now.
    private func commands(in playsets: Playsets) -> Set<SectionCommand> {
        var commands: Set<SectionCommand> = [.sortPlaysets]
        let hasPlayset = selectedName(in: playsets) != nil
        if canEdit {
            commands.formUnion([.newPlayset, .newPlaysetFromGame, .importPlayset])
            if hasPlayset { commands.formUnion([.duplicatePlayset, .renamePlayset, .moveToTrash]) }
        }
        if hasPlayset, !editing.isSaving { commands.insert(.exportPlayset) }
        return commands
    }

    private func perform(_ command: SectionCommand, in playsets: Playsets) {
        let name = selectedName(in: playsets)
        switch command {
        case .newPlayset: nameRequest = .new(.empty)
        case .newPlaysetFromGame: nameRequest = .new(.gameSideFiles)
        case .importPlayset: isChoosingImport = true
        case .duplicatePlayset: if let name { nameRequest = .duplicate(name) }
        case .renamePlayset: if let name { nameRequest = .rename(name) }
        case .exportPlayset: if let name { Task { await export(name) } }
        case .moveToTrash: deleteRequest = name
        default: break
        }
    }

    private func run(_ request: NameRequest, name: String) async {
        let given = await editing.perform { (core: Core) async throws(PlaysetEditFailure) -> String in
            switch request {
            case .new(let start):
                try await core.createPlayset(named: name, from: start)
                return name
            case .duplicate(let source):
                try await core.duplicatePlayset(named: source, as: name)
                return name
            case .rename(let old): return try await core.renamePlayset(named: old, to: name)
            case .importFile(let file): return try await core.importPlayset(from: file, as: name)
            }
        }
        guard let given else { return }
        router.chosenPlaysetName = given
        if given != name { renamedTo = given }
    }

    /// Switches to the temporary playset: no playset is current.
    private func useTemporaryPlayset() async {
        await editing.perform { (core: Core) async throws(PlaysetEditFailure) in try await core.useTemporaryPlayset(trash: AppSetup.current.trash) }
    }

    /// Converts the Load Order Mod playsets, then says which were left where they are and why.
    private func convertLoadOrderModPlaysets() async {
        let conversion = await editing.perform { (core: Core) async throws(PlaysetEditFailure) in try await core.convertLoadOrderModPlaysets() }
        loadOrderModPlaysets = await model.core.loadOrderModPlaysetsToConvert()
        guard let conversion else { return }
        let notes = conversion.skipped.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" } + [conversion.stopped].compactMap { $0.map { "Stopped: \($0)" } }
        if !notes.isEmpty { editing.failure = notes.joined(separator: "\n") }
    }

    /// Whether playsets can be changed now: writes are allowed and no change is under way.
    private var canEdit: Bool {
        PlaysetWriteAccess(model.coexistence).isAllowed && !editing.isSaving
    }

    /// Asks where to save a copy of the playset, then has the core save it there.
    private func export(_ name: String) async {
        guard let file = await SavePanel.chooseFile(named: "\(name).json", type: .json) else { return }
        if await editing.perform({ (core: Core) async throws(PlaysetEditFailure) in try core.exportPlayset(named: name, to: file) }) != nil {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    /// The kinds of file an import reads, as the core names them.
    private static let importTypes = Core.importablePlaysetExtensions.compactMap { UTType(filenameExtension: $0) }

    /// Imports the first dropped playset file or log zip.
    private func importDropped(_ urls: [URL]) {
        let file = urls.first(where: Core.isImportablePlaysetFile)
        guard let file else { return }
        Task { await importPlayset(from: file) }
    }

    /// Imports a file under its own name, or asks for another when a playset has that name or
    /// it can't be a playset's name.
    private func importPlayset(from file: URL) async {
        let imported = await editing.perform { (core: Core) async throws(PlaysetEditFailure) -> String? in
            do throws(PlaysetEditFailure) {
                return try await core.importPlayset(from: file)
            } catch {
                switch error {
                case .nameTaken, .invalidName: return nil
                default: throw error
                }
            }
        }
        switch imported {
        case let name??: router.chosenPlaysetName = name
        case .some(nil): nameRequest = .importFile(file)
        case nil: break
        }
    }

    /// The chosen playset while it still exists, else the **Current playset**, else the first
    /// one listed.
    private func selectedName(in playsets: Playsets) -> String? {
        if let chosenName = router.chosenPlaysetName, playsets.playset(named: chosenName) != nil { return chosenName }
        return playsets.current?.name ?? playsets.listed(in: order, matching: search).first?.name
    }

    private func selection(in playsets: Playsets) -> Binding<String?> {
        Binding { selectedName(in: playsets) } set: { router.chosenPlaysetName = $0 }
    }

    @ViewBuilder
    private func detail(in playsets: Playsets) -> some View {
        if let name = selectedName(in: playsets), let playset = playsets.playset(named: name) {
            PlaysetDetail(model: model, playset: playset, editing: editing)
        } else {
            ContentUnavailableView("No playsets", systemImage: "list.bullet.rectangle",
                                   description: Text("The Skyve folder has no playset files."))
        }
    }
}

/// Skyve's Merge and Exclude: another playset's mods and assets added to, or removed from, the
/// **Current playset**, which is then applied.
private struct CombineRequest: Identifiable {
    enum Kind { case merge, exclude }

    var kind: Kind
    var other: String
    var current: String

    var id: String { "\(kind)-\(other)" }

    var edit: PlaysetEdit {
        switch kind {
        case .merge: .mergeEntries(fromPlaysetNamed: other)
        case .exclude: .removeEntries(ofPlaysetNamed: other)
        }
    }

    var title: String {
        switch kind {
        case .merge: "Add \(other)'s mods and assets to \(current)?"
        case .exclude: "Remove \(other)'s mods and assets from \(current)?"
        }
    }

    var actionTitle: String {
        switch kind {
        case .merge: "Merge"
        case .exclude: "Exclude"
        }
    }

    var message: String {
        switch kind {
        case .merge: "Each of \(other)'s mods is enabled or disabled as \(other) has it. \(current) is then applied, or the apply waits while the game runs."
        case .exclude: "Harmony, Patch Loader and the Companion mod stay. \(current) is then applied, or the apply waits while the game runs."
        }
    }
}

/// What the name sheet is asked for.
private enum NameRequest: Identifiable {
    case new(PlaysetStart)
    case duplicate(String)
    case rename(String)
    case importFile(URL)

    var id: String {
        switch self {
        case .new(let start): "new-\(start)"
        case .duplicate(let name): "duplicate-\(name)"
        case .rename(let name): "rename-\(name)"
        case .importFile(let file): "import-\(file.path(percentEncoded: false))"
        }
    }

    var title: String {
        switch self {
        case .new(.empty): "New empty playset"
        case .new(.gameSideFiles): "New playset from what the game loads now"
        case .duplicate(let name): "Duplicate \(name)"
        case .rename(let name): "Rename \(name)"
        case .importFile(let file): "\(Core.importedPlaysetName(of: file)) is taken or can't be a playset name. Import \(file.lastPathComponent) as"
        }
    }

    var actionTitle: String {
        switch self {
        case .new: "Create"
        case .duplicate: "Duplicate"
        case .rename: "Rename"
        case .importFile: "Import"
        }
    }

    func initialName(suggested: String) -> String {
        switch self {
        case .new: suggested
        case .duplicate(let name): "\(name) copy"
        case .rename(let name): name
        case .importFile(let file): "\(Core.importedPlaysetName(of: file)) (imported)"
        }
    }
}

/// What the playset list's context menu does to one playset, by its name.
private struct PlaysetListActions {
    let duplicate: (String) -> Void
    let rename: (String) -> Void
    let export: (String) -> Void
    let delete: (String) -> Void
    let combine: (CombineRequest) -> Void
    /// Export writes nothing of the game's or Skyve's, so only a change under way stops it.
    let canExport: Bool
}

/// The playset list, with Wine Skyve's notices and unreadable files above it.
private struct PlaysetList: View {
    let playsets: Playsets
    /// The playsets shown, in the chosen order and matching the search.
    let listed: [Playset]
    @Binding var selection: String?
    /// Whether playsets can be changed now.
    let canEdit: Bool
    let actions: PlaysetListActions
    /// Load Order Mod playsets Skyve would convert, by name.
    let loadOrderModPlaysets: [String]
    let convertLoadOrderModPlaysets: () -> Void
    let useTemporaryPlayset: () -> Void

    var body: some View {
        List(selection: $selection) {
            if !playsets.notices.isEmpty || !playsets.problems.isEmpty || !loadOrderModPlaysets.isEmpty {
                Section {
                    if !loadOrderModPlaysets.isEmpty {
                        LabeledContent {
                            Button("Convert", action: convertLoadOrderModPlaysets)
                                .disabled(!canEdit)
                                .help("Make a playset of each, and move its file into LOMPlaysets/Legacy, as Skyve does")
                        } label: {
                            Label("Load Order Mod playsets to convert: \(loadOrderModPlaysets.formatted())", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .selectionDisabled()
                    }
                    ForEach(playsets.notices, id: \.self) { notice in
                        PlaysetNoticeLabel(notice: notice)
                            .selectionDisabled()
                    }
                    ForEach(playsets.problems, id: \.file) { problem in
                        Label("\(problem.file.lastPathComponent): \(problem.message)", systemImage: "xmark.octagon")
                            .foregroundStyle(.red)
                            .selectionDisabled()
                    }
                }
            }
            Section {
                LabeledContent {
                    if playsets.currentPlaysetName != nil {
                        Button("Use", action: useTemporaryPlayset)
                            .disabled(!canEdit)
                            .help("Stop having a current playset, as Skyve's temporary playset does: CurrentPlayset is moved to the Trash")
                    }
                } label: {
                    Text("Temporary playset")
                    Text(playsets.currentPlaysetName == nil ? "Current · the game's files as they are" : "Use it to have no current playset, leaving the game's files as they are")
                }
                .selectionDisabled()
            }
            Section("Playsets") {
                if listed.isEmpty, !playsets.playsets.isEmpty {
                    ContentUnavailableView.search
                        .selectionDisabled()
                }
                ForEach(listed) { playset in
                    PlaysetRow(playset: playset)
                        .tag(Optional(playset.name))
                        .contextMenu { menu(for: playset) }
                }
            }
        }
        // Delete asks to move the chosen playset to the Trash, as Move to Trash… does.
        .onDeleteCommand {
            if canEdit, let selection { actions.delete(selection) }
        }
    }
}

private extension PlaysetList {
    /// Duplicate, Rename, Export and Move to Trash, and for every other playset, Merge into and
    /// Exclude from the **Current playset**.
    @ViewBuilder
    func menu(for playset: Playset) -> some View {
        Button("Duplicate…", systemImage: "plus.square.on.square") { actions.duplicate(playset.name) }
            .disabled(!canEdit)
        Button("Rename…", systemImage: "pencil") { actions.rename(playset.name) }
            .disabled(!canEdit)
        Button("Export…", systemImage: "square.and.arrow.up") { actions.export(playset.name) }
            .disabled(!actions.canExport)
        if let current = playsets.current, !playset.isCurrent {
            Divider()
            Button("Add Its Mods and Assets to \(current.name)") { actions.combine(CombineRequest(kind: .merge, other: playset.name, current: current.name)) }
                .disabled(!canEdit)
            Button("Remove Its Mods and Assets from \(current.name)", role: .destructive) { actions.combine(CombineRequest(kind: .exclude, other: playset.name, current: current.name)) }
                .disabled(!canEdit)
        }
        Divider()
        Button("Move to Trash…", systemImage: "trash", role: .destructive) { actions.delete(playset.name) }
            .disabled(!canEdit)
    }
}

private struct PlaysetRow: View {
    @Environment(\.shownDate) private var shownDate
    let playset: Playset

    var body: some View {
        LabeledContent {
            if playset.isFavorite {
                Image(systemName: "star.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Favourite")
            }
        } label: {
            Text(playset.name)
            Text("\(playset.modCount) mods, \(playset.assetCount) assets\nLast used \(playset.lastUsed, format: shownDate.style)\(playset.isTemporary ? " · Temporary" : "")")
        }
        .accessibilityElement(children: .combine)
        .badge(playset.isCurrent ? Text("Current") : nil)
    }
}

/// A notice about the playsets, such as Wine Skyve opening a different playset.
struct PlaysetNoticeLabel: View {
    let notice: PlaysetNotice

    var body: some View {
        Label(notice.message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.orange)
    }
}

private extension PlaysetNotice {
    var message: String {
        switch self {
        case let .wineSkyveCurrentPlaysetDiffers(bottle, wineSkyvePlayset, currentPlayset):
            "Wine Skyve in bottle \(bottle) would open \(wineSkyvePlayset ?? "no playset"), not \(currentPlayset ?? "no playset")."
        }
    }
}
