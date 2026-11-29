import Foundation

/// How the report's list is ordered and grouped.
public enum CompatibilitySortOrder: String, Sendable, Hashable, CaseIterable {
    /// Most severe first, in a group per severity.
    case severity
    /// By package name, in one group.
    case name
    /// In a group per category, most severe first in each.
    case category
}

/// What the report's list shows: one severity or all, a search over package names and
/// messages, and the order.
public struct CompatibilityListFilter: Sendable, Hashable {
    /// The one severity shown, or `nil` for all.
    public var severity: CompatibilitySeverity?
    public var searchText: String
    public var sortOrder: CompatibilitySortOrder

    public init(severity: CompatibilitySeverity? = nil, searchText: String = "", sortOrder: CompatibilitySortOrder = .severity) {
        self.severity = severity
        self.searchText = searchText
        self.sortOrder = sortOrder
    }

    func matches(_ item: CompatibilityItem) -> Bool {
        if let severity, item.severity != severity { return false }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        return [item.packageName, item.message, item.note ?? ""].contains { $0.localizedStandardContains(query) }
    }
}

/// The report's list as the filter shows it.
public struct CompatibilityListing: Sendable, Equatable {
    /// A heading the list groups its items under.
    public enum Group: Sendable, Hashable {
        case severity(CompatibilitySeverity)
        case category(CompatibilityCategory)
        /// Every item that isn't snoozed, when sorted by name.
        case all
        /// The snoozed items, always last.
        case snoozed
    }

    public struct Section: Sendable, Equatable, Identifiable {
        public var group: Group
        public var items: [CompatibilityItem]

        public var id: Group { group }
    }

    /// The items shown, in order.
    public var items: [CompatibilityItem]
    /// The items shown, grouped in order.
    public var sections: [Section]
    /// Every listed item of each package shown, which Apply All picks from, so a package's top
    /// action is the one it runs even when the filter hides it, as Skyve's list, which filters
    /// packages, does.
    public var itemsOfShownPackages: [CompatibilityItem]

    /// The items shown that are among `selected`. A selection the filter hides doesn't count.
    public func selectedItems(_ selected: Set<CompatibilityItem.ID>) -> [CompatibilityItem] {
        items.filter { selected.contains($0.id) }
    }

    /// The packages of `items`, each once, in order.
    public static func packages(of items: [CompatibilityItem]) -> [Package.ID] {
        var seen: Set<Package.ID> = []
        return items.map(\.package).filter { seen.insert($0).inserted }
    }

    /// The **Workshop ids** of the packages of `items`, each once, in order.
    public static func workshopIDs(of items: [CompatibilityItem]) -> [WorkshopID] {
        packages(of: items).compactMap(\.workshopID)
    }
}

extension CompatibilityReport {
    /// The listed items that `filter` shows, sorted and grouped as it says.
    public func listing(_ filter: CompatibilityListFilter) -> CompatibilityListing {
        let byName: (CompatibilityItem, CompatibilityItem) -> Bool = { lhs, rhs in
            switch lhs.packageName.localizedStandardCompare(rhs.packageName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: (rhs.severity, lhs.id) < (lhs.severity, rhs.id)
            }
        }
        let shown = listedItems.filter(filter.matches)
        // `items` is already most severe first, then by package name, which the category
        // groups keep.
        let sorted = filter.sortOrder == .name ? shown.sorted(by: byName) : shown
        let unsnoozed = sorted.filter { !$0.isSnoozed }
        var sections: [CompatibilityListing.Section] = switch filter.sortOrder {
        case .severity:
            CompatibilitySeverity.allCases.reversed().map { severity in .init(group: .severity(severity), items: unsnoozed.filter { $0.severity == severity }) }
        case .name:
            [.init(group: .all, items: unsnoozed)]
        case .category:
            CompatibilityCategory.allCases.map { category in .init(group: .category(category), items: unsnoozed.filter { $0.category == category }) }
        }
        sections.append(.init(group: .snoozed, items: sorted.filter(\.isSnoozed)))
        sections.removeAll { $0.items.isEmpty }
        let shownPackages = Set(shown.map(\.package))
        return CompatibilityListing(
            items: sections.flatMap(\.items),
            sections: sections,
            itemsOfShownPackages: listedItems.filter { shownPackages.contains($0.package) }
        )
    }
}

/// A change the report's Actions menu makes to the packages of the items it acts on, as
/// Skyve's report menu does.
public enum CompatibilityBulkAction: String, Sendable, Hashable, CaseIterable {
    /// Includes each package's mod, enabled, and its assets in the **Current playset**.
    case include
    /// Leaves each package out of the **Current playset**, except a **Required mod**.
    case exclude
    /// Queues each Workshop package to unsubscribe at the next game start, except a
    /// **Required mod**. A local package is left as it is.
    case unsubscribe
}

extension Core {
    /// Makes `action`'s change to the packages of these report items, as the report reads now
    /// in `scope`: one edit of the **Current playset**, which is then applied (or held as a
    /// **Pending apply** while the game runs), or one change to the **Subscription queue**.
    /// Items no longer in the report are skipped. **Required mods** are never left out.
    ///
    /// In **Read-only mode** it refuses and writes nothing.
    @discardableResult
    public func performCompatibilityBulkAction(
        _ action: CompatibilityBulkAction, on ids: [CompatibilityItem.ID], scope: CompatibilityScope, treatingOptionalAsRequired: Bool = false
    ) async throws(CompatibilityActionFailure) -> CompatibilityActionOutcome {
        let playsets = await playsets()
        let library = await library()
        let report = await compatibilityReport(scope: scope, library: library, playsets: playsets, treatingOptionalAsRequired: treatingOptionalAsRequired)
        let wanted = Set(ids)
        let packages = CompatibilityListing.packages(of: report.items.filter { wanted.contains($0.id) }).compactMap(library.package)
        let plan = switch action {
        case .include:
            CompatibilityActionPlan(edits: packages.flatMap(CompatibilityActionPlan.Edit.including))
        case .exclude:
            CompatibilityActionPlan(edits: packages.filter { !$0.isRequired }.flatMap(CompatibilityActionPlan.Edit.excluding))
        case .unsubscribe:
            CompatibilityActionPlan(unsubscribe: packages.filter { !$0.isRequired }.compactMap(\.id.workshopID))
        }
        return try await perform(plan, playsets: playsets)
    }
}
