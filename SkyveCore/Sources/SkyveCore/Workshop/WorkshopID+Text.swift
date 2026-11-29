import Foundation

extension WorkshopID {
    /// Every Workshop id in `text`, once each, in order: each run of 8 to 20 digits, as Skyve's
    /// text and clipboard imports read them. A Workshop link gives its id.
    public static func ids(in text: String) -> [WorkshopID] {
        var seen: Set<WorkshopID> = []
        return text.matches(of: /\d{8,20}/).compactMap { match in
            UInt64(match.output).map(WorkshopID.init(rawValue:))
        }
        .filter { seen.insert($0).inserted }
    }
}
