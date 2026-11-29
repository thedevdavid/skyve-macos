import Foundation

extension Playsets {
    /// The playset with this name, as the core names playsets, or `nil` when there is none.
    public func playset(named name: String) -> Playset? {
        playsets.first { $0.name == name }
    }
}
