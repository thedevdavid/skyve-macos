import Foundation

/// The installed **Packages** and the newest file date of each, when the app last ran:
/// `Notifications/LastPackages.json` in the app's own storage folder. Only this app writes it,
/// through the ``WriteGate``'s app-storage check. Dates are kept to the full precision the file
/// system gives, so an unchanged package never reads as updated.
struct PackageHistoryStore {
    var storage: URL?

    /// The file's path inside the app's storage folder.
    static let relativePath = "Notifications/LastPackages.json"

    private var file: URL? { storage?.appending(path: Self.relativePath) }

    /// The record, or `nil` when there is none or it doesn't decode.
    func read() -> [PackageHistoryKey: Date]? {
        guard let file, let data = try? Data(contentsOf: file),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return nil }
        return Dictionary(entries.map { ($0.key, $0.newestFile) }, uniquingKeysWith: max)
    }

    func record(_ packages: [PackageHistoryKey: Date], gate: WriteGate) throws {
        guard let file else { throw OutsideAppStorage(file: URL(filePath: Self.relativePath)) }
        let entries = packages.map { Entry(key: $0.key, newestFile: $0.value) }
        try gate.writeJSONToAppStorage(entries, at: file, in: storage, outputFormatting: [.sortedKeys])
    }

    /// One package, with the date as seconds since the reference date, which round-trips
    /// exactly.
    private struct Entry: Codable {
        var key: PackageHistoryKey
        var newestFile: Date
    }
}

/// How the record names a **Package**: a Workshop package by its **Workshop id**, a local one by
/// its source and its path inside that source, so choosing other folders for the game's files
/// never makes every package read as new.
enum PackageHistoryKey: Hashable, Codable {
    case workshop(id: UInt64)
    case local(source: String, relativePath: String)

    init(_ package: Package) {
        switch package.id {
        case .workshop(let id): self = .workshop(id: id.rawValue)
        case .local: self = .local(source: "\(package.source)", relativePath: package.relativePath)
        }
    }
}
