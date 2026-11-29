import Foundation

/// Walks the package sources under the roots and builds the ``Library``.
struct LibraryScan {
    var roots: Roots

    /// DLL names that make a package a **Required mod**, matched as Skyve does, by file name.
    static let requiredDLLs: Set<String> = ["citiesharmony.dll", "patchloadermod.dll", CompanionMod.dllName.lowercased()]

    func library() -> Library {
        let record = WorkshopRecord(contentsOf: WorkshopRecord.file(forWorkshop: roots.workshop))
        let game = roots.seenByGame
        let cache = AssetInfoCache(contentsOf: roots.skyveFolder.appending(path: AssetInfoCache.fileName))

        var packages: [Package] = []
        for folder in subfolders(of: roots.workshop) {
            guard let id = WorkshopID(folder.lastPathComponent) else { continue }
            let item = record?.items[id]
                ?? WorkshopItem(subscription: record == nil ? .unknown : .notSubscribed)
            packages.append(package(
                .workshop(id), source: .workshop, folder: folder, gameRoot: game.workshop, cache: cache, workshopItem: item
            ))
        }
        packages.sort { $0.id.workshopID ?? 0 < $1.id.workshopID ?? 0 }

        let local: [(PackageSource, URL, String)] = [
            (.localMods, roots.gameData.appending(path: GamePaths.localModsFolder, directoryHint: .isDirectory), game.localMods),
            (.gameMods, roots.gameInstall.appending(path: GamePaths.gameModsFolder, directoryHint: .isDirectory), game.gameMods),
            (.localAssets, roots.gameData.appending(path: GamePaths.localAssetsFolder, directoryHint: .isDirectory), game.localAssets),
        ]
        for (source, root, gameRoot) in local {
            packages += subfolders(of: root).map { folder in
                package(.local(PackagePath.normalised(folder)), source: source, folder: folder, gameRoot: gameRoot, cache: cache)
            }
            if source == .localAssets {
                packages += looseAssets(in: root).map { file in
                    package(.local(PackagePath.normalised(file)), source: source, folder: file, gameRoot: gameRoot, cache: cache)
                }
            }
        }
        return Library(packages: packages, workshopRecord: record?.state)
    }

    // MARK: Packages

    private func package(
        _ id: Package.ID,
        source: PackageSource,
        folder: URL,
        gameRoot: String,
        cache: AssetInfoCache,
        workshopItem: WorkshopItem? = nil
    ) -> Package {
        let files = self.files(in: folder)
        let folderName = folder.lastPathComponent
        let gamePath = "\(gameRoot)/\(folderName)"

        let assets = files.filter { $0.url.lastPathComponent.lowercased().hasSuffix(".crp") }.map { file in
            let fileName = file.url.lastPathComponent
            let inSource = file.relativePath.isEmpty ? folderName : "\(folderName)/\(file.relativePath)"
            return Asset(
                name: cache.name(source: source, relativePath: inSource) ?? String(fileName.dropLast(4)),
                fileName: fileName,
                path: PackagePath.normalised(file.url),
                relativePath: file.relativePath.isEmpty ? fileName : file.relativePath,
                gamePath: file.relativePath.isEmpty ? gamePath : "\(gamePath)/\(file.relativePath)",
                size: file.size,
                localTime: file.modified
            )
        }

        let dlls = files.filter { $0.relativePath.lowercased().hasSuffix(".dll") }.map { file in
            let metadata = AssemblyMetadata(contentsOf: file.url)
            return ModDLL(
                relativePath: file.relativePath,
                assemblyName: metadata?.name,
                version: metadata?.version,
                isUserMod: metadata?.implementsUserMod ?? false
            )
        }

        return Package(
            id: id,
            source: source,
            folder: folder,
            path: PackagePath.normalised(folder),
            relativePath: folderName,
            gamePath: gamePath,
            mod: mod(dlls: dlls, source: source, folderName: folderName),
            modState: nil,
            assets: assets,
            size: files.reduce(0) { $0 + $1.size },
            isRequired: dlls.contains { Self.requiredDLLs.contains(fileName($0.relativePath).lowercased()) },
            workshopItem: workshopItem,
            localTime: files.compactMap(\.modified).max()
        )
    }

    private func mod(dlls: [ModDLL], source: PackageSource, folderName: String) -> Mod? {
        guard let first = dlls.first else { return nil }
        let userMod = dlls.first(where: \.isUserMod)
        let main = userMod ?? first
        let name = userMod.map { stem($0.relativePath) } ?? (source == .workshop ? stem(first.relativePath) : folderName)
        return Mod(name: name, version: main.version, mainDLL: main.relativePath, dlls: dlls)
    }

    // MARK: Files

    private struct File {
        var url: URL
        /// The path inside the package; empty when the package is this one file.
        var relativePath: String
        var size: Int64
        var modified: Date?
    }

    /// Every regular file under a package folder, sorted by path, leaving out Finder's
    /// `.DS_Store`. A file package is its own file.
    private func files(in folder: URL) -> [File] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        if let values = try? folder.resourceValues(forKeys: keys), values.isRegularFile == true {
            return [File(url: folder, relativePath: "", size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)]
        }
        let base = folder.standardizedFileURL.path(percentEncoded: false).withTrailingSlash
        var files: [File] = []
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
        while let url = enumerator?.nextObject() as? URL {
            guard url.lastPathComponent != ".DS_Store",
                let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true
            else { continue }
            let path = url.standardizedFileURL.path(percentEncoded: false)
            guard path.hasPrefix(base) else { continue }
            files.append(File(url: url, relativePath: String(path.dropFirst(base.count)), size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate))
        }
        return files.sorted { PackagePath.precedes($0.relativePath, $1.relativePath) }
    }

    private func subfolders(of root: URL) -> [URL] {
        children(of: root).filter { FileManager.default.directoryExists(at: $0) }
    }

    private func looseAssets(in root: URL) -> [URL] {
        children(of: root).filter { $0.pathExtension.lowercased() == "crp" && !FileManager.default.directoryExists(at: $0) }
    }

    private func children(of root: URL) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return names.filter { !$0.hasPrefix(".") }
            .sorted(by: PackagePath.precedes)
            .map { root.appending(path: $0) }
    }

    private func fileName(_ relativePath: String) -> String {
        relativePath.split(separator: "/").last.map(String.init) ?? relativePath
    }

    private func stem(_ relativePath: String) -> String {
        let name = fileName(relativePath)
        return name.lowercased().hasSuffix(".dll") ? String(name.dropLast(4)) : name
    }
}

extension Package.ID {
    var workshopID: WorkshopID? {
        if case .workshop(let id) = self { id } else { nil }
    }
}

extension WorkshopItem {
    init(subscription: SubscriptionState) {
        self.init(subscription: subscription, manifest: nil, latestManifest: nil, timeUpdated: nil, latestTimeUpdated: nil)
    }
}

/// How the core writes and orders package paths.
enum PackagePath {
    /// Forward slashes, repeated separators collapsed, no trailing slash. Case is kept.
    static func normalised(_ url: URL) -> String {
        var path = url.path(percentEncoded: false).replacingOccurrences(of: "\\", with: "/")
        while path.contains("//") { path = path.replacingOccurrences(of: "//", with: "/") }
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// A stable order that ignores case and compares digit runs as numbers.
    static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        switch lhs.compare(rhs, options: [.caseInsensitive, .numeric]) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs < rhs
        }
    }
}

private extension String {
    var withTrailingSlash: String { hasSuffix("/") ? self : self + "/" }
}
