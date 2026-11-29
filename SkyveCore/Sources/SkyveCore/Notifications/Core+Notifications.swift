import Foundation

/// The **Packages** that are new or updated since the app last ran, as Skyve's update
/// notifications find them.
public struct PackagesSinceLastSession: Sendable, Equatable {
    /// Installed now and not when the app last ran.
    public var new: [Package.ID]
    /// Installed both times, with a file in the folder written since.
    public var updated: [Package.ID]

    public var isEmpty: Bool { new.isEmpty && updated.isEmpty }
}

extension Core {
    /// Compares the installed **Packages** with the ones recorded when the app last ran, then
    /// records these, as Skyve does with its `LastPackages.json`. A package is updated when the
    /// newest file in its folder was written after the recorded date.
    ///
    /// Call it once per app run, with the first library read. With no record, or one that
    /// doesn't decode, it records the packages and reports nothing, so the first run never
    /// lists every package as new. A library with no packages, or read while the **Workshop
    /// folder** is missing, is never recorded. A Workshop package is known by its **Workshop
    /// id**, a local one by its path inside its source folder.
    public func takePackagesSinceLastSession(in library: Library) async -> PackagesSinceLastSession {
        var changes = PackagesSinceLastSession(new: [], updated: [])
        // A missing Workshop folder, such as a wrong folder choice, would record a library
        // without its Workshop packages, and they would all read as new once it is right.
        let workshopFolder = roots.workshop.path(percentEncoded: false)
        guard !library.packages.isEmpty, FileManager.default.fileExists(atPath: workshopFolder) else { return changes }
        let store = PackageHistoryStore(storage: roots.appStorage)
        let recorded = store.read()
        var current: [PackageHistoryKey: Date] = [:]
        for package in library.packages {
            let key = PackageHistoryKey(package)
            let newest = Self.newestFileDate(in: package.folder) ?? .distantPast
            current[key] = newest
            guard let recorded else { continue }
            if let previous = recorded[key] {
                if newest > previous { changes.updated.append(package.id) }
            } else {
                changes.new.append(package.id)
            }
        }
        try? store.record(current, gate: writeGate)
        return changes
    }

    /// The installed copies of Skyve's **Companion mod** and of the Load Order Tool's mods it
    /// replaced, found by their main DLL's file name as Skyve finds them. More than one means
    /// they fight over the same files.
    public func companionModCopies(in library: Library) -> [Package.ID] {
        library.packages.filter { package in
            guard let mainDLL = package.mod?.mainDLL else { return false }
            let name = (mainDLL as NSString).lastPathComponent.lowercased()
            return Self.companionModDLLs.contains(name)
        }.map(\.id)
    }

    /// Whether the **Companion mod** has written its asset cache, `AssetInfoCache.xml` in the
    /// **Skyve folder**, which names the **Assets**. It writes it while the game runs, so it is
    /// missing until the game has run once with the mod.
    public func companionAssetCacheExists() -> Bool {
        let file = roots.skyveFolder.appending(path: AssetInfoCache.fileName)
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
    }

    /// The **Companion mod** and the Load Order Tool's two, lowercased.
    private static let companionModDLLs: Set<String> = Set([CompanionMod.dllName, "LoadOrderMod.dll", "LoadOrderModTwo.dll"].map { $0.lowercased() })

    /// When the newest file in a package's folder was written, or the file itself for a loose
    /// asset. `nil` for an empty or unreadable folder.
    private static func newestFileDate(in folder: URL) -> Date? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        if let values = try? folder.resourceValues(forKeys: keys), values.isRegularFile == true {
            return values.contentModificationDate
        }
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return nil }
        var newest: Date?
        for case let file as URL in files {
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let date = values.contentModificationDate else { continue }
            newest = max(newest ?? date, date)
        }
        return newest
    }
}
