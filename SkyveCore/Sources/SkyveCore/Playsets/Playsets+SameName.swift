extension Playsets {
    /// Whether two playset names name the same playset, as Skyve compares them: ignoring case,
    /// with an empty name as none. `CurrentPlayset` may name a playset in another case than its
    /// file, and a link or option names it as the player typed it, so the app compares names
    /// only through this. It is the rule ``Core/requests(fromArguments:)`` and the playset edits
    /// find a playset's file by.
    public static func isSamePlayset(_ first: String?, _ second: String?) -> Bool {
        PlaysetsReader.sameName(first, second)
    }
}
