import AppKit
import SkyveCore
import SwiftUI

/// The right-click menu of the Mods and Assets tables, on the rows it was opened on, as
/// Skyve's package menu: include or exclude everything in their packages, download them
/// again, show them in Finder or on the Workshop, copy what names them, and move them to
/// the Trash.
struct PackageMenu<Row: LibraryRow>: View {
    let rows: [Row]
    let library: Library
    let context: LibraryEditContext
    let workshop: WorkshopUpdatesModel
    let core: Core
    /// Asks to move these to the Trash, after the player confirms.
    let requestTrash: (TrashRequest) -> Void
    @AppStorage(IncludedEnabledSetting.key) private var keepsApart = false
    @AppStorage(LinkModAssetsSetting.key) private var linksModAssets = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        let packages = self.packages
        let workshopIDs = packages.compactMap(\.workshopID)
        let trash = trashRequest
        Button(rows.count == 1 ? "Include Everything in the Package" : "Include Selected", systemImage: "checkmark.circle") {
            context.run(includedEdits(true))
        }
        .disabled(!context.isAllowed)
        Button(rows.count == 1 ? "Exclude Everything in the Package" : "Exclude Selected", systemImage: "xmark.circle") {
            context.run(includedEdits(false))
        }
        .disabled(!context.isAllowed)
        Divider()
        if !workshopIDs.isEmpty {
            Button("Download Again", systemImage: "arrow.down.circle") {
                Task { await workshop.run(WorkshopSteamCommand.redownload(workshopIDs)) }
            }
            .help("Asks Steam to download the Workshop items again")
        }
        Button("Show in Finder", systemImage: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting(locations)
        }
        if workshopIDs.count == 1, let id = workshopIDs.first {
            Button("Open Workshop Page", systemImage: "safari") { openURL(workshopPageURL(id)) }
        }
        Menu("Copy", systemImage: "doc.on.doc") {
            Button("Name\(rows.count == 1 ? "" : "s")") { Clipboard.copy(rows.map(\.name)) }
            if !workshopIDs.isEmpty {
                Button("Workshop Link\(workshopIDs.count == 1 ? "" : "s")") { Clipboard.copy(workshopIDs.map { workshopWebLink($0).absoluteString }) }
                Button("Workshop ID\(workshopIDs.count == 1 ? "" : "s")") { Clipboard.copy(workshopIDs.map(\.description)) }
                Divider()
                Button("Author Names") { copyAuthors(of: workshopIDs) { $0.name } }
                Button("Author Links") { copyAuthors(of: workshopIDs) { $0.pageURL.absoluteString } }
                Button("Author Steam IDs") { copyAuthors(of: workshopIDs) { String($0.userID) } }
            }
        }
        Divider()
        Button("Move to Trash…", systemImage: "trash", role: .destructive) { requestTrash(trash) }
            .disabled(trash.targets.isEmpty || !context.writeAccess.isAllowed)
    }

    /// The rows' packages, each once, in the rows' order.
    private var packages: [Package] {
        var seen: Set<Package.ID> = []
        return rows.compactMap { seen.insert($0.packageID).inserted ? library.package($0.packageID) : nil }
    }

    /// As Skyve does: one row includes or excludes all of its package, its mod as its Included
    /// toggle does and each of its assets; several rows, each row as its Included toggle does,
    /// so with Link Mod Assets on a mod's assets follow it. A **Required mod** stays included.
    private func includedEdits(_ isOn: Bool) -> [PlaysetEdit] {
        guard rows.count == 1 else {
            return rows.flatMap { $0.includedEdits(isOn, keepingEnabledApart: keepsApart, linkingModAssets: linksModAssets) }
        }
        return packages.flatMap { package in
            let mod = package.mod == nil ? []
                : ModRow.includedEdits(of: package.id, isRequired: package.isRequired, assetGamePaths: [], isOn, keepingEnabledApart: keepsApart)
            return mod + package.assets.map { .setAssetIncluded(gamePath: $0.gamePath, isOn) }
        }
    }

    /// What Show in Finder selects: a local asset's own file, else the package's folder.
    private var locations: [URL] {
        var seen: Set<URL> = []
        return rows.compactMap { row in
            (row.location ?? library.package(row.packageID)?.folder).flatMap { seen.insert($0).inserted ? $0 : nil }
        }
    }

    private var trashRequest: TrashRequest {
        TrashRequest(rows, in: library)
    }

    private func copyAuthors(of ids: [WorkshopID], _ text: @escaping @Sendable (WorkshopAuthor) -> String?) {
        Task {
            let authors = await core.workshopAuthors()
            Clipboard.copy(ids.compactMap { authors[$0].flatMap(text) })
        }
    }
}

/// What the player asked to move to the Trash, with the names the confirmation lists.
struct TrashRequest {
    var targets: [TrashTarget] = []
    var names: [String] = []

    /// What Move to Trash moves for `rows`, as Skyve's Delete does, and what to call each in
    /// the confirmation. What the core keeps from the Trash, the game's own mods and the
    /// **Required mods** with their assets, is left out.
    init<Row: LibraryRow>(_ rows: [Row], in library: Library) {
        for row in rows where !targets.contains(row.trashTarget) {
            guard let package = library.package(row.packageID), package.reasonKeptFromTrash == nil else { continue }
            targets.append(row.trashTarget)
            names.append(row.trashTarget == .package(row.packageID) ? package.displayName : row.name)
        }
    }

    /// The confirmation's title.
    var title: String {
        targets.count == 1 ? "Move \(names.first ?? "it") to the Trash?" : "Move these \(targets.count) to the Trash?"
    }

    /// The confirmation's message: what is moved, and what a Workshop package's move means.
    var message: String {
        let listed: String = targets.count == 1 ? "" : "\(names.formatted(.list(type: .and))).\n\n"
        let movesWorkshopPackage: Bool = targets.contains { if case .package(.workshop) = $0 { true } else { false } }
        let workshop: String = movesWorkshopPackage
            ? "A Workshop asset takes its whole package with it, and a Workshop package stays subscribed, so Steam may download it again. "
            : ""
        return "\(listed)\(workshop)Anything moved can be put back from the Trash."
    }
}

/// An item's Workshop page on the web, the link Skyve copies; ``workshopPageURL(_:)`` opens it
/// in Steam instead.
func workshopWebLink(_ id: WorkshopID) -> URL {
    URL(string: "https://steamcommunity.com/workshop/filedetails/?id=\(id)")!
}
