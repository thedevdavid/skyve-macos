import Foundation

extension Core {
    /// What Save Log Bundle… does once the player has chosen `destination`: builds the log
    /// bundle as of `now` and saves it there, atomically, through the write gate, anywhere
    /// outside every root.
    public func saveLogBundle(to destination: URL, now: Date = .now) async throws(ExportFailure) {
        try saveLogBundle(await logBundle(now: now), to: destination)
    }
}
