import Foundation

extension Core {
    /// The installed **Packages** the playset named `name` includes, whole or partly, that the
    /// **Compatibility snapshot** says don't suit `usage`, in the library's order: what Skyve offers to exclude
    /// when a playset's usage is picked. Any usage suits everything, and with no snapshot, or a
    /// package it doesn't review (every local one), nothing is unsuited. A **Required mod**,
    /// which stays included anyway, is never listed.
    public func packagesUnsuited(for usage: PlaysetUsage, inPlaysetNamed name: String) async -> [Package] {
        guard usage != .any,
              let catalogue = CompatibilityStore(storage: roots.appStorage).snapshotData()?.catalogue,
              let playset = await playsets().playsets.first(where: { PlaysetsReader.sameName($0.name, name) })
        else { return [] }
        let usages = Dictionary(catalogue.packages.map { ($0.id, $0.usage) }, uniquingKeysWith: { first, _ in first })
        return LibraryScan(roots: roots).library().packages
            .filter { package in
                guard !package.isRequired, let id = package.id.workshopID, let suited = usages[id] else { return false }
                return suited & usage.rawValue != usage.rawValue && playset.inclusion(of: package) != .absent
            }
    }
}
