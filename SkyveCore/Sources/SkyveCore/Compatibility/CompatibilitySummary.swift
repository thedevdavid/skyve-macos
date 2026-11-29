/// The dashboard's summary of a **Compatibility report**, as Skyve's: how many installed
/// packages with a **Mod**, and without one, have problems, and how many items of each
/// severity. Snoozed items count toward none of them.
public struct CompatibilitySummary: Sendable, Equatable {
    /// Whether the report lists anything that isn't snoozed.
    public var hasProblems: Bool
    /// The installed packages with a **Mod** that the listed items are about.
    public var modsWithProblems: Int
    /// The installed packages without a **Mod**, only **Assets**, that the listed items are about.
    public var assetsWithProblems: Int
    private var itemCounts: [CompatibilitySeverity: Int]

    /// How many listed items have this severity.
    public func itemCount(of severity: CompatibilitySeverity) -> Int {
        itemCounts[severity] ?? 0
    }

    init(_ report: CompatibilityReport, in library: Library) {
        let listed = report.listedItems.filter { !$0.isSnoozed }
        let packages = Set(listed.map(\.package)).compactMap(library.package)
        hasProblems = !listed.isEmpty
        modsWithProblems = packages.count { $0.mod != nil }
        assetsWithProblems = packages.count { $0.mod == nil }
        itemCounts = listed.reduce(into: [:]) { counts, item in counts[item.severity, default: 0] += 1 }
    }
}

extension CompatibilityReport {
    /// The report summed up for the dashboard, its packages looked up in `library`.
    public func summary(in library: Library) -> CompatibilitySummary {
        CompatibilitySummary(self, in: library)
    }
}
