import Foundation

/// Skyve's compatibility catalogue, as Wine Skyve caches it in `CompatibilityDataCache.json`.
///
/// Enum values stay raw numbers: an unknown one must not make the whole catalogue unreadable.
/// Their meanings follow Skyve's `Skyve.Compatibility` domain, read for behaviour only.
struct CompatibilityCatalogue: Decodable, Sendable {
    var packages: [Entry]
    var authors: [Author]
    var blacklistedIDs: [UInt64]
    var blacklistedNames: [String]

    /// One reviewed Workshop item.
    struct Entry: Decodable, Sendable {
        var id: WorkshopID
        var name: String
        var fileName: String
        var authorID: UInt64
        var note: String
        /// `PackageStability`.
        var stability: Int
        /// `PackageType`: 0 is a generic package, which includes every ordinary mod.
        var type: Int
        /// `PackageUsage`: the playset usages the package suits, as flags; -1, Skyve's default
        /// when the catalogue has none, suits every usage.
        var usage: Int32
        var requiredDLCs: [UInt32]
        var statuses: [Rule]
        var interactions: [Rule]
        /// Whether one of its links is to its source on GitHub (`LinkType` 2).
        var hasSourceLink: Bool

        enum CodingKeys: String, CodingKey {
            case id = "SteamId", name = "Name", fileName = "FileName", authorID = "AuthorId", note = "Note"
            case stability = "Stability", type = "Type", usage = "Usage", requiredDLCs = "RequiredDLCs"
            case statuses = "Statuses", interactions = "Interactions", links = "Links"
        }

        private struct Link: Decodable {
            var type: Int?
            enum CodingKeys: String, CodingKey { case type = "Type" }
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = WorkshopID(try container.decode(UInt64.self, forKey: .id))
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            fileName = try container.decodeIfPresent(String.self, forKey: .fileName) ?? ""
            authorID = try container.decodeIfPresent(UInt64.self, forKey: .authorID) ?? 0
            note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
            stability = try container.decodeIfPresent(Int.self, forKey: .stability) ?? 0
            type = try container.decodeIfPresent(Int.self, forKey: .type) ?? 0
            usage = try container.decodeIfPresent(Int32.self, forKey: .usage) ?? -1
            requiredDLCs = try container.decodeIfPresent([UInt32].self, forKey: .requiredDLCs) ?? []
            statuses = try container.decodeIfPresent([Rule].self, forKey: .statuses) ?? []
            interactions = try container.decodeIfPresent([Rule].self, forKey: .interactions) ?? []
            hasSourceLink = (try? container.decodeIfPresent([Link].self, forKey: .links))??.contains { $0.type == 2 } ?? false
        }
    }

    /// A status of one package (`PackageStatus`), or an interaction with others
    /// (`PackageInteraction`). Each carries the severity Skyve gives it.
    struct Rule: Decodable, Sendable {
        /// `StatusType` for a status, `InteractionType` for an interaction.
        var type: Int
        /// `StatusAction`.
        var action: Int
        var packages: [WorkshopID]
        var note: String
        /// `NotificationType`: higher is more severe, 0 is nothing to report.
        var notification: Int

        enum CodingKeys: String, CodingKey {
            case type = "Type", action = "Action", packages = "Packages", note = "Note", notification = "Notification"
        }

        /// A rule Skyve adds itself, from a package's type or Steam's data, at the level it gives it.
        init(type: Int, action: Int, packages: [WorkshopID] = [], notification: Int) {
            self.type = type
            self.action = action
            self.packages = packages
            note = ""
            self.notification = notification
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(Int.self, forKey: .type)
            action = try container.decodeIfPresent(Int.self, forKey: .action) ?? 0
            packages = (try container.decodeIfPresent([UInt64].self, forKey: .packages) ?? []).map { WorkshopID(rawValue: $0) }
            note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
            notification = try container.decodeIfPresent(Int.self, forKey: .notification) ?? 0
        }
    }

    struct Author: Decodable, Sendable {
        var id: UInt64
        var name: String
        var isRetired: Bool
        var isMalicious: Bool

        enum CodingKeys: String, CodingKey {
            case id = "SteamId", name = "Name", isRetired = "Retired", isMalicious = "Malicious"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UInt64.self, forKey: .id)
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            isRetired = try container.decodeIfPresent(Bool.self, forKey: .isRetired) ?? false
            isMalicious = try container.decodeIfPresent(Bool.self, forKey: .isMalicious) ?? false
        }
    }

    enum CodingKeys: String, CodingKey {
        case packages = "Packages", authors = "Authors", blacklistedIDs = "BlackListedIds", blacklistedNames = "BlackListedNames"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        packages = try container.decode([Entry].self, forKey: .packages)
        authors = try container.decodeIfPresent([Author].self, forKey: .authors) ?? []
        blacklistedIDs = try container.decodeIfPresent([UInt64].self, forKey: .blacklistedIDs) ?? []
        blacklistedNames = try container.decodeIfPresent([String].self, forKey: .blacklistedNames) ?? []
    }

    init(json data: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: data.droppingByteOrderMark)
    }
}

/// Wine Skyve's cache of public Steam data, `SteamModsCache.json`, keyed by Workshop id.
struct WineSkyveSteamMods: Sendable {
    struct Item: Decodable, Sendable {
        var name: String
        var tags: [String]
        var requiredItems: [WorkshopID]
        var isRemoved: Bool
        var isIncompatible: Bool
        /// The Steam user who published it, 0 when unknown.
        var authorID: UInt64
        /// Its Workshop description, when Skyve cached it.
        var description: String?
        /// When it was last updated on the Workshop.
        var updated: Date?

        enum CodingKeys: String, CodingKey {
            case name = "Name", tags = "Tags", requiredItems = "RequiredPackageIds"
            case isRemoved = "IsRemoved", isIncompatible = "IsIncompatible", authorID = "AuthorId"
            case description = "Description", updated = "ServerTime"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
            tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
            requiredItems = (try container.decodeIfPresent([UInt64].self, forKey: .requiredItems) ?? []).map { WorkshopID(rawValue: $0) }
            isRemoved = try container.decodeIfPresent(Bool.self, forKey: .isRemoved) ?? false
            isIncompatible = try container.decodeIfPresent(Bool.self, forKey: .isIncompatible) ?? false
            authorID = try container.decodeIfPresent(UInt64.self, forKey: .authorID) ?? 0
            description = try? container.decodeIfPresent(String.self, forKey: .description)
            updated = (try? container.decodeIfPresent(String.self, forKey: .updated)).flatMap { $0.flatMap { try? Date($0, strategy: .iso8601) } }
        }
    }

    var items: [WorkshopID: Item]

    init(json data: Data) throws {
        let decoded = try JSONDecoder().decode([String: Item].self, from: data.droppingByteOrderMark)
        items = Dictionary(decoded.compactMap { key, item in WorkshopID(key).map { ($0, item) } }) { first, _ in first }
    }
}

/// Wine Skyve's cache of the game's DLCs, `SteamDlcsCache.json`: their names by app id.
struct WineSkyveSteamDLCs: Sendable {
    var names: [UInt32: String]

    init(json data: Data) throws {
        struct DLC: Decodable {
            var Id: UInt32
            var Name: String?
        }
        let decoded = try JSONDecoder().decode([DLC].self, from: data.droppingByteOrderMark)
        names = Dictionary(decoded.compactMap { dlc in dlc.Name.map { (dlc.Id, $0) } }) { first, _ in first }
    }
}

extension Data {
    /// The bytes without a leading UTF-8 byte-order mark.
    var droppingByteOrderMark: Data {
        starts(with: [0xEF, 0xBB, 0xBF]) ? dropFirst(3) : self
    }
}

extension WorkshopID: Codable {}
