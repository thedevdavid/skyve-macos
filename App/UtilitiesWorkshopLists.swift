import AppKit
import SkyveCore
import SwiftUI
import UniformTypeIdentifiers

/// Lists of Workshop items from a collection link, a text file, the clipboard, a BOB config or
/// a Loading Screen Mod assets report, as Skyve's Utilities make them. Each opens as a list
/// with Subscribe All and Unsubscribe All.
struct WorkshopListsSection: View {
    let model: AppModel
    @State private var collectionLink = ""
    @State private var shown: ShownList?
    @State private var isLoading = false
    @State private var failure: String?
    @State private var importKind = FileKind.textFile
    @State private var isImporting = false
    @State private var importFolder: URL?

    var body: some View {
        Section {
            HStack {
                TextField("Collection", text: $collectionLink, prompt: Text("Collection link or id"))
                    .onSubmit { load(.collection(link: collectionLink), title: "Collection") }
                Button("Load") { load(.collection(link: collectionLink), title: "Collection") }
                    .disabled(collectionLink.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            LabeledContent("Workshop ids") {
                HStack {
                    Button("From Text File…") { choose(.textFile) }
                    Button("From Clipboard") {
                        load(.clipboard(Clipboard.text), title: "Clipboard")
                    }
                }
            }
            LabeledContent("BOB config") {
                Button("Open BOB-config.xml…") { choose(.bobConfig) }
            }
            LabeledContent("Loading Screen Mod report") {
                HStack {
                    Button("Missing Assets…") { choose(.missingAssets) }
                    Button("Unused Assets…") { choose(.unusedAssets) }
                }
            }
            .sheet(item: $shown) { shown in
                WorkshopListSheet(title: shown.title, list: shown.list, model: model)
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: importKind.types) { result in
                guard case .success(let url) = result else { return }
                load(importKind.source(url), title: importKind.title)
            }
            .fileDialogDefaultDirectory(importFolder)
            if isLoading { ProgressView("Asking Steam…") }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } header: {
            Text("Workshop lists")
        } footer: {
            Text("Each list can be subscribed to or unsubscribed from at once, through the Subscription queue.")
        }
        .disabled(isLoading)
    }

    private func load(_ source: WorkshopIDSource, title: String) {
        isLoading = true
        failure = nil
        Task {
            defer { isLoading = false }
            do throws(WorkshopIDListError) {
                let list = try await model.core.workshopIDList(source, using: AppSetup.current.steamClient)
                if list.items.isEmpty, list.dropped.isEmpty {
                    failure = "\(title) names no Workshop items"
                } else {
                    shown = ShownList(title: title, list: list)
                }
            } catch {
                failure = error.message
            }
        }
    }

    private func choose(_ kind: FileKind) {
        importKind = kind
        importFolder = kind.folder(model.core)
        isImporting = true
    }

    /// The file the player is choosing, and what it is read as.
    private enum FileKind: Hashable {
        case textFile, bobConfig, missingAssets, unusedAssets

        var types: [UTType] {
            switch self {
            // Skyve reads any file for its ids.
            case .textFile: [.data]
            case .bobConfig: [.xml]
            case .missingAssets, .unusedAssets: [.html]
            }
        }

        /// Where the panel opens, as Skyve's: BOB writes its config in the game data folder, and
        /// Loading Screen Mod its reports where its settings say.
        func folder(_ core: Core) -> URL? {
            switch self {
            case .textFile: nil
            case .bobConfig: core.roots.gameData
            case .missingAssets, .unusedAssets: core.loadingScreenReportFolder()
            }
        }

        var title: String {
            switch self {
            case .textFile: "Text file"
            case .bobConfig: "BOB config"
            case .missingAssets: "Missing assets"
            case .unusedAssets: "Unused assets"
            }
        }

        func source(_ url: URL) -> WorkshopIDSource {
            switch self {
            case .textFile: .textFile(url)
            case .bobConfig: .bobConfig(url)
            case .missingAssets: .missingAssetsReport(url)
            case .unusedAssets: .unusedAssetsReport(url)
            }
        }
    }
}

private struct ShownList: Identifiable {
    let id = UUID()
    let title: String
    let list: WorkshopIDList
}

/// One list of Workshop items, with Subscribe All and Unsubscribe All.
private struct WorkshopListSheet: View {
    let title: String
    let list: WorkshopIDList
    let model: AppModel
    let workshop: WorkshopUpdatesModel
    @Environment(\.dismiss) private var dismiss

    init(title: String, list: WorkshopIDList, model: AppModel) {
        self.title = title
        self.list = list
        self.model = model
        workshop = .shared(for: model.core)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                // A sheet has no title bar, so the title and count head the sheet.
                VStack(alignment: .leading) {
                    Text(title).font(.title2.bold())
                    Text(list.items.count == 1 ? "1 item" : "\(list.items.count) items")
                        .foregroundStyle(.secondary)
                }
                .padding()
                Table(list.items) {
                    TableColumn("Name") { item in Text(item.title ?? "Workshop item \(item.id)") }
                        .width(min: 200, ideal: 300)
                    TableColumn("Workshop id") { item in
                        Text(item.id.description).monospacedDigit().textSelection(.enabled)
                    }
                    .width(min: 90, ideal: 110)
                    TableColumn("State") { item in Text(state(of: item)).foregroundStyle(.secondary) }
                        .width(min: 120, ideal: 200)
                }
                .frame(minHeight: 200)
                Form {
                    if !list.dropped.isEmpty || list.detailsProblem != nil {
                        Section {
                            if !list.dropped.isEmpty {
                                Text("Left out \(list.dropped.count), blacklisted or removed from the Workshop, as Skyve does.")
                            }
                            if let problem = list.detailsProblem {
                                Label("Steam's item details could not be fetched, so some titles are missing: \(problem)", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    Section {
                        BulkSubscriptionControls(
                            ids: list.ids,
                            core: model.core,
                            revision: model.previewRevision,
                            library: model.library,
                            workshop: workshop,
                            coexistence: model.coexistence
                        )
                    }
                    Section {
                        let notInstalled = list.items.filter { !$0.isInstalled }.map(\.id)
                        Button("Download All") {
                            Task { await workshop.run(WorkshopSteamCommand.redownload(notInstalled)) }
                        }
                        .disabled(notInstalled.isEmpty)
                        .help("Asks Steam to download the items that aren't installed, as Skyve's Download All does")
                        if let error = workshop.commandError {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }
                .formStyle(.grouped)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 620, idealWidth: 700, minHeight: 560, idealHeight: 640)
        .task { workshop.reloadQueue() }
    }

    private func state(of item: WorkshopListItem) -> String {
        switch workshop.queue?.change(of: item.id) {
        case .subscribes: "Subscribes at next game start"
        case .unsubscribes: "Unsubscribes at next game start"
        case nil: item.isInstalled ? "Installed" : "Not installed"
        }
    }
}
