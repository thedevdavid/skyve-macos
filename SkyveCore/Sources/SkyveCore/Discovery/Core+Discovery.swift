import Foundation

/// Which locations the core found and which are missing, and the problems found, such as a
/// missing **Companion mod**.
public struct Discovery: Sendable, Equatable {
    /// Every location in a fixed order, found or not.
    public var locations: [LocationStatus]
    public var problems: [DiscoveryProblem]

    public func location(_ location: Location) -> LocationStatus? {
        locations.first { $0.location == location }
    }
}

/// A folder the core reads from.
public enum Location: Sendable, Hashable, CaseIterable {
    case gameInstall
    case steam
    case workshop
    case gameData
    case skyveFolder

    public var name: String {
        switch self {
        case .gameInstall: "Game"
        case .steam: "Steam"
        case .workshop: "Workshop folder"
        case .gameData: "Game data folder"
        case .skyveFolder: "Skyve folder"
        }
    }
}

public struct LocationStatus: Sendable, Equatable {
    public var location: Location
    public var url: URL
    public var isFound: Bool
}

public enum DiscoveryProblem: Sendable, Hashable {
    /// The location's folder does not exist.
    case missing(Location)
    /// Skyve's **Companion mod** is not in the Workshop folder, so the game ignores the
    /// **Game-side files**.
    case companionModMissing
    /// The **Companion mod** is installed, but Steam's **Workshop record** doesn't list it as
    /// subscribed, so Steam may remove it.
    case companionModNotSubscribed

    public var message: String {
        switch self {
        case .missing(let location):
            "\(location.name) not found"
        case .companionModMissing:
            "Skyve's companion mod (Workshop item \(CompanionMod.workshopID)) is not installed. Without it the game ignores the playset files."
        case .companionModNotSubscribed:
            "Skyve's companion mod (Workshop item \(CompanionMod.workshopID)) is installed but not subscribed in Steam."
        }
    }
}

/// Skyve's in-game mod.
enum CompanionMod {
    static let workshopID: WorkshopID = 2881031511
    static let dllName = "SkyveMod.dll"
}

extension Roots {
    /// The **Skyve folder**, `Skyve/` in the Game data folder.
    var skyveFolder: URL {
        gameData.appending(path: "Skyve", directoryHint: .isDirectory)
    }
}

extension Core {
    public func discovery() async -> Discovery {
        let urls: [(Location, URL)] = [
            (.gameInstall, roots.gameInstall),
            (.steam, roots.steam),
            (.workshop, roots.workshop),
            (.gameData, roots.gameData),
            (.skyveFolder, roots.skyveFolder),
        ]
        let locations = urls.map { location, url in
            LocationStatus(location: location, url: url, isFound: FileManager.default.directoryExists(at: url))
        }

        var problems = locations.filter { !$0.isFound }.map { DiscoveryProblem.missing($0.location) }
        let companionDLL = roots.workshop.appending(path: "\(CompanionMod.workshopID)/\(CompanionMod.dllName)")
        if !FileManager.default.fileExists(at: companionDLL) {
            problems.append(.companionModMissing)
        } else if let record = WorkshopRecord(contentsOf: WorkshopRecord.file(forWorkshop: roots.workshop)),
            record.items[CompanionMod.workshopID] == nil
        {
            problems.append(.companionModNotSubscribed)
        }
        return Discovery(locations: locations, problems: problems)
    }
}
