import Foundation
import Synchronization

/// One snoozed report item, as Skyve's `CompatibilitySnoozed.json` stores it: the package's
/// **Workshop id** and the item's report type, status or interaction type, and action. Skyve
/// matches a report item on all four, so a snooze outlasts a catalogue update that keeps the
/// rule.
struct CompatibilitySnooze: Sendable, Hashable, Codable {
    var workshopID: UInt64
    var reportType: Int
    var statusType: Int
    var statusAction: Int

    enum CodingKeys: String, CodingKey {
        case workshopID = "SteamId"
        case reportType = "ReportType"
        case statusType = "StatusType"
        case statusAction = "StatusAction"
    }
}

/// The rule types Skyve gives report items that come from no catalogue status or interaction,
/// as its snoozes store them, and the types this app gives its own Steam rules, from 2000,
/// which no Skyve rule has.
enum SnoozeRuleType {
    /// Skyve's `Incompatible` stability, which it reports Steam's incompatible flag under.
    static let incompatible = 99
    /// Skyve's `AuthorRetired` stability.
    static let authorRetired = 96
    /// Skyve's status type for missing DLCs.
    static let missingDLC = 1000
    /// Skyve's interaction type for a package others need.
    static let requiredBy = 9999
    /// Skyve's catalogue blacklist, which Skyve doesn't report as an item.
    static let blacklisted = 2001
}

/// Skyve's `ReportType` for optional packages, which this app reports with required ones.
let optionalPackagesReportType = 3

/// The player's snoozed report items, `Compatibility/CompatibilitySnoozed.json` in the app's
/// storage, in Skyve's format and bytes. Until the player snoozes or resets anything here, the
/// snoozes are those imported with the **Compatibility snapshot** from Wine Skyve; after that,
/// the app's own file is kept, and importing again doesn't replace it.
struct CompatibilitySnoozeStore {
    var storage: URL?

    static let fileName = "CompatibilitySnoozed.json"
    private static let saving = Mutex(())

    private var file: URL? { storage?.appending(path: "Compatibility/\(Self.fileName)") }
    private var imported: URL? { storage?.appending(path: "Compatibility/Snapshot/\(Self.fileName)") }

    /// The snoozes in their stored order. A file that can't be read reads as none.
    func read() -> [CompatibilitySnooze] {
        for url in [file, imported].compactMap(\.self) {
            guard var data = try? Data(contentsOf: url) else { continue }
            if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }
            return (try? JSONDecoder().decode([CompatibilitySnooze].self, from: data)) ?? []
        }
        return []
    }

    /// Snoozes or unsnoozes, as Skyve's toggle does: an unsnoozed item leaves the list, and a
    /// snoozed one is added at its end once.
    func set(_ snoozes: [CompatibilitySnooze], snoozed: Bool, gate: WriteGate) throws(CompatibilitySnoozeFailure) {
        try Self.saving.withLock { _ throws(CompatibilitySnoozeFailure) in
            let changing = Set(snoozes)
            var list = read().filter { !changing.contains($0) }
            if snoozed {
                var seen: Set<CompatibilitySnooze> = []
                list += snoozes.filter { seen.insert($0).inserted }
            }
            try save(list, gate: gate)
        }
    }

    /// Clears every snooze. Skyve deletes its file; the app keeps an empty list, so the snoozes
    /// imported from Wine Skyve don't come back.
    func reset(gate: WriteGate) throws(CompatibilitySnoozeFailure) {
        try Self.saving.withLock { _ throws(CompatibilitySnoozeFailure) in try save([], gate: gate) }
    }

    private func save(_ list: [CompatibilitySnooze], gate: WriteGate) throws(CompatibilitySnoozeFailure) {
        guard let file else { throw .noAppStorage }
        do {
            try gate.writeToAppStorage(Self.bytes(of: list), at: file, in: storage)
        } catch {
            throw .writeFailed(String(describing: error))
        }
    }

    /// The list as Skyve's Newtonsoft writer saves it: 2-space indent, CRLF, no byte-order
    /// mark and no trailing newline.
    static func bytes(of list: [CompatibilitySnooze]) -> Data {
        guard !list.isEmpty else { return Data("[]".utf8) }
        let entries = list.map { snooze in
            [
                "  {",
                "    \"SteamId\": \(snooze.workshopID),",
                "    \"ReportType\": \(snooze.reportType),",
                "    \"StatusType\": \(snooze.statusType),",
                "    \"StatusAction\": \(snooze.statusAction)",
                "  }",
            ].joined(separator: "\r\n")
        }
        return Data(("[\r\n" + entries.joined(separator: ",\r\n") + "\r\n]").utf8)
    }
}

/// Why a snooze change wasn't saved.
public enum CompatibilitySnoozeFailure: Error, Sendable, Equatable {
    /// The app has no storage folder.
    case noAppStorage
    case writeFailed(String)

    public var message: String {
        switch self {
        case .noAppStorage: "The app has no storage folder."
        case .writeFailed(let reason): "The snoozes couldn't be saved: \(reason)"
        }
    }
}

extension CompatibilityItem {
    /// Whether the item can be snoozed: Skyve keys a snooze by **Workshop id**, so an item about
    /// a local package can't be.
    public var canSnooze: Bool { snooze != nil }
}

extension Core {
    /// Snoozes or unsnoozes report items. A snoozed item stays in the report, marked, and
    /// doesn't count toward its package's severity. Snoozes are kept in the app's storage, so
    /// Read-only mode doesn't refuse them. Items that can't be snoozed are skipped.
    public func setSnoozed(_ snoozed: Bool, for items: [CompatibilityItem]) throws(CompatibilitySnoozeFailure) {
        let snoozes = items.compactMap(\.snooze)
        guard !snoozes.isEmpty else { return }
        try CompatibilitySnoozeStore(storage: roots.appStorage).set(snoozes, snoozed: snoozed, gate: writeGate)
    }

    /// Clears every snooze, those imported from Wine Skyve included.
    public func resetSnoozes() throws(CompatibilitySnoozeFailure) {
        try CompatibilitySnoozeStore(storage: roots.appStorage).reset(gate: writeGate)
    }
}
