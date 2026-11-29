import Foundation

/// One DLC as a **Playset**'s DLC list shows it, with whether the playset excludes it.
public struct PlaysetDLCChoice: Sendable, Equatable, Identifiable {
    /// The DLC's Steam app id.
    public var id: UInt32
    /// The DLC, or `nil` for an id the playset excludes that the ``DLCList`` doesn't know.
    public var dlc: DLC?
    public var isExcluded: Bool
}

extension DLCList {
    /// Every DLC the list knows, by display name, then each id `playset` excludes that the list
    /// doesn't know, in the playset's order, so a toggle can include it again.
    public func choices(for playset: Playset) -> [PlaysetDLCChoice] {
        let excluded = Set(playset.excludedDLCs)
        let known = dlcs
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            .map { PlaysetDLCChoice(id: $0.id, dlc: $0, isExcluded: excluded.contains($0.id)) }
        let knownIDs = Set(dlcs.map(\.id))
        var seen = Set<UInt32>()
        let unknown = playset.excludedDLCs
            .filter { !knownIDs.contains($0) && seen.insert($0).inserted }
            .map { PlaysetDLCChoice(id: $0, dlc: nil, isExcluded: true) }
        return known + unknown
    }
}
