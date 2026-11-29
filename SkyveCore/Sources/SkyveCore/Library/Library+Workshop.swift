import Foundation

extension Library {
    /// The installed Workshop package with this **Workshop id**, or `nil` when it isn't installed.
    public func package(workshopID id: WorkshopID) -> Package? {
        package(.workshop(id))
    }
}
