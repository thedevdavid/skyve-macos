import Foundation

/// A tree read from Valve's text KeyValues format, used by Steam's `.vdf` and `.acf` files.
///
/// Keys are matched ignoring case, as Steam does. Malformed input gives a partial tree, never
/// an error: a half-written file just has fewer entries.
struct KeyValues: Sendable, Equatable {
    /// The text of a leaf entry; `nil` for a section.
    var value: String?
    /// A section's entries in file order; empty for a leaf.
    var entries: [(key: String, value: KeyValues)]

    static func == (lhs: KeyValues, rhs: KeyValues) -> Bool {
        lhs.value == rhs.value
            && lhs.entries.count == rhs.entries.count
            && zip(lhs.entries, rhs.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }

    subscript(key: String) -> KeyValues? {
        entries.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    init(value: String? = nil, entries: [(key: String, value: KeyValues)] = []) {
        self.value = value
        self.entries = entries
    }

    /// Reads a whole file's text; the result is the file's top-level section.
    init(parsing text: String) {
        var tokens = KeyValuesTokens(text: text)
        self = Self.section(from: &tokens)
    }

    private static func section(from tokens: inout KeyValuesTokens) -> KeyValues {
        var entries: [(key: String, value: KeyValues)] = []
        while let token = tokens.next() {
            guard case .string(let key) = token else { break }
            switch tokens.next() {
            case .string(let value): entries.append((key, KeyValues(value: value)))
            case .open: entries.append((key, section(from: &tokens)))
            case .close, nil: return KeyValues(entries: entries)
            }
        }
        return KeyValues(entries: entries)
    }
}

private enum KeyValuesToken {
    case string(String)
    case open
    case close
}

private struct KeyValuesTokens {
    var scalars: String.UnicodeScalarView.SubSequence

    init(text: String) {
        scalars = text.unicodeScalars[...]
    }

    mutating func next() -> KeyValuesToken? {
        while let scalar = scalars.first {
            switch scalar {
            case "{": scalars.removeFirst(); return .open
            case "}": scalars.removeFirst(); return .close
            case "\"": scalars.removeFirst(); return .string(quoted())
            case "/" where scalars.dropFirst().first == "/":
                while let next = scalars.first, next != "\n" { scalars.removeFirst() }
            case _ where scalar.properties.isWhitespace:
                scalars.removeFirst()
            default:
                return .string(bare())
            }
        }
        return nil
    }

    private mutating func quoted() -> String {
        var result = String.UnicodeScalarView()
        while let scalar = scalars.popFirst(), scalar != "\"" {
            guard scalar == "\\", let escaped = scalars.popFirst() else {
                result.append(scalar)
                continue
            }
            switch escaped {
            case "n": result.append("\n")
            case "t": result.append("\t")
            default: result.append(escaped)
            }
        }
        return String(result)
    }

    private mutating func bare() -> String {
        var result = String.UnicodeScalarView()
        while let scalar = scalars.first, !scalar.properties.isWhitespace, !"{}\"".unicodeScalars.contains(scalar) {
            result.append(scalars.removeFirst())
        }
        return String(result)
    }
}
