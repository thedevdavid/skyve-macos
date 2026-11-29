import Foundation

/// The Mods and Assets search, as Skyve reads its search box: terms separated by commas, any
/// of which may match; a term after `+` must match, and a term after `-` must not. A term is
/// matched as one piece of text anywhere in a row's fields, ignoring case and accents, so
/// "road planner" is one term.
///
/// Where it differs from Skyve on purpose: `+` and `-` are operators only at the start of the
/// text or after a comma or a space, so a name such as "42-plots" is one term, where Skyve
/// reads it as "42" without "plots". A pasted Workshop link (`…filedetails/?id=<id>`) searches
/// for its **Workshop id**, as in Skyve.
public struct LibrarySearch: Sendable, Equatable {
    /// Terms of which at least one must match, when there are any.
    public var anyOf: [String] = []
    /// Terms that must all match.
    public var allOf: [String] = []
    /// Terms none of which may match.
    public var noneOf: [String] = []

    public init(_ text: String) {
        let text = Self.workshopID(inLink: text) ?? text
        var term = ""
        var operation: Character?
        var previous: Character?
        func finish() {
            let trimmed = term.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                switch operation {
                case "+": allOf.append(trimmed)
                case "-": noneOf.append(trimmed)
                default: anyOf.append(trimmed)
                }
            }
            term = ""
            operation = nil
        }
        for character in text {
            if character == "," {
                finish()
            } else if character == "+" || character == "-", previous.map({ $0.isWhitespace || $0 == "," }) ?? true {
                finish()
                operation = character
            } else {
                term.append(character)
            }
            previous = character
        }
        finish()
    }

    /// Nothing to search for: every row matches.
    public var isEmpty: Bool { anyOf.isEmpty && allOf.isEmpty && noneOf.isEmpty }

    /// Whether a row whose searchable fields are `text` matches.
    public func matches(_ text: String) -> Bool {
        func has(_ term: String) -> Bool {
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        if noneOf.contains(where: has) { return false }
        if !anyOf.isEmpty, !anyOf.contains(where: has) { return false }
        return allOf.allSatisfy(has)
    }

    /// The **Workshop id** in a pasted Workshop link, as Skyve turns one into its id.
    public static func workshopID(inLink text: String) -> String? {
        guard let match = text.firstMatch(of: /filedetails\/\?id=(\d+)/) else { return nil }
        return String(match.1)
    }
}
