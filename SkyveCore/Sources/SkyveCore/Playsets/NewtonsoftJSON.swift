/// A JSON document as Newtonsoft.Json reads and writes it, kept lossless for Skyve's files.
///
/// Member order, string lexemes and number lexemes are kept exactly as read, so unknown
/// fields survive and re-serialising reproduces the bytes of any file Skyve wrote.
/// Whitespace is not kept: ``NewtonsoftJSON/indentedBytes`` writes Newtonsoft's indented style.
indirect enum NewtonsoftJSON: Sendable, Equatable {
    case object([Member])
    case array([NewtonsoftJSON])
    case string(Lexeme)
    /// The number exactly as written, such as `-1` or `1.50`.
    case number(String)
    case bool(Bool)
    case null

    struct Member: Sendable, Equatable {
        var key: Lexeme
        var value: NewtonsoftJSON
    }

    /// A string's raw text between its quotes, escapes included.
    struct Lexeme: Sendable, Equatable {
        var raw: String

        /// The string with its escapes decoded. `\u` escapes are UTF-16 code units, so
        /// surrogate pairs combine as they do in .NET.
        var decoded: String {
            guard raw.utf8.contains(UInt8(ascii: "\\")) else { return raw }
            var units: [UInt16] = []
            var scalars = raw.unicodeScalars.makeIterator()
            while let scalar = scalars.next() {
                guard scalar == "\\", let escape = scalars.next() else {
                    units.append(contentsOf: scalar.utf16)
                    continue
                }
                switch escape {
                case "b": units.append(0x08)
                case "f": units.append(0x0C)
                case "n": units.append(0x0A)
                case "r": units.append(0x0D)
                case "t": units.append(0x09)
                case "u":
                    var hex = String.UnicodeScalarView()
                    for _ in 0..<4 { if let digit = scalars.next() { hex.append(digit) } }
                    units.append(UInt16(String(hex), radix: 16) ?? 0xFFFD)
                default: units.append(contentsOf: escape.utf16)
                }
            }
            return String(decoding: units, as: UTF16.self)
        }
    }

    // MARK: Reading values

    subscript(key: String) -> NewtonsoftJSON? {
        guard case .object(let members) = self else { return nil }
        return members.first { $0.key.decoded == key }?.value
    }

    var string: String? {
        if case .string(let lexeme) = self { return lexeme.decoded }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    var array: [NewtonsoftJSON]? {
        if case .array(let elements) = self { return elements }
        return nil
    }

    var isNull: Bool { self == .null }

    func integer<Integer: FixedWidthInteger>(as type: Integer.Type = Integer.self) -> Integer? {
        if case .number(let lexeme) = self { return Integer(lexeme) }
        return nil
    }
}

// MARK: - Parsing

struct NewtonsoftJSONError: Error, Sendable, Equatable, CustomStringConvertible {
    var offset: Int
    var reason: String

    var description: String { "\(reason) at byte \(offset)" }
}

extension NewtonsoftJSON {
    /// Parses one JSON document from UTF-8 bytes. A leading byte-order mark is skipped, as
    /// .NET's `File.ReadAllText` does.
    init(parsing bytes: some Collection<UInt8>) throws(NewtonsoftJSONError) {
        var parser = Parser(bytes: Array(bytes))
        parser.skipByteOrderMark()
        self = try parser.value()
        parser.skipWhitespace()
        guard parser.isAtEnd else { throw parser.error("Unexpected content after the document") }
    }

    private struct Parser {
        let bytes: [UInt8]
        var index = 0

        var isAtEnd: Bool { index >= bytes.count }

        func error(_ reason: String) -> NewtonsoftJSONError {
            NewtonsoftJSONError(offset: index, reason: reason)
        }

        mutating func skipByteOrderMark() {
            if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { index = 3 }
        }

        mutating func skipWhitespace() {
            while !isAtEnd {
                switch bytes[index] {
                case 0x20, 0x09, 0x0A, 0x0D: index += 1
                default: return
                }
            }
        }

        mutating func value() throws(NewtonsoftJSONError) -> NewtonsoftJSON {
            skipWhitespace()
            guard !isAtEnd else { throw error("Unexpected end of file") }
            switch bytes[index] {
            case UInt8(ascii: "{"): return try object()
            case UInt8(ascii: "["): return try array()
            case UInt8(ascii: "\""): return .string(try lexeme())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(number())
            default: throw error("Unexpected character")
            }
        }

        mutating func object() throws(NewtonsoftJSONError) -> NewtonsoftJSON {
            index += 1
            var members: [Member] = []
            skipWhitespace()
            if consume(UInt8(ascii: "}")) { return .object(members) }
            repeat {
                skipWhitespace()
                guard !isAtEnd, bytes[index] == UInt8(ascii: "\"") else { throw error("Expected a property name") }
                let key = try lexeme()
                skipWhitespace()
                guard consume(UInt8(ascii: ":")) else { throw error("Expected ':'") }
                members.append(Member(key: key, value: try value()))
                skipWhitespace()
            } while consume(UInt8(ascii: ","))
            guard consume(UInt8(ascii: "}")) else { throw error("Expected ',' or '}'") }
            return .object(members)
        }

        mutating func array() throws(NewtonsoftJSONError) -> NewtonsoftJSON {
            index += 1
            var elements: [NewtonsoftJSON] = []
            skipWhitespace()
            if consume(UInt8(ascii: "]")) { return .array(elements) }
            repeat {
                elements.append(try value())
                skipWhitespace()
            } while consume(UInt8(ascii: ","))
            guard consume(UInt8(ascii: "]")) else { throw error("Expected ',' or ']'") }
            return .array(elements)
        }

        mutating func lexeme() throws(NewtonsoftJSONError) -> Lexeme {
            index += 1
            let start = index
            while !isAtEnd, bytes[index] != UInt8(ascii: "\"") {
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            guard !isAtEnd else { throw error("Unterminated string") }
            guard let raw = String(validating: bytes[start..<index], as: UTF8.self) else {
                throw NewtonsoftJSONError(offset: start, reason: "String is not valid UTF-8")
            }
            index += 1
            return Lexeme(raw: raw)
        }

        mutating func number() -> String {
            let start = index
            let numberBytes = Set("+-0123456789.eE".utf8)
            while !isAtEnd, numberBytes.contains(bytes[index]) { index += 1 }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        mutating func literal(_ word: String) throws(NewtonsoftJSONError) {
            guard bytes[index...].starts(with: word.utf8) else { throw error("Unexpected character") }
            index += word.utf8.count
        }

        mutating func consume(_ byte: UInt8) -> Bool {
            guard !isAtEnd, bytes[index] == byte else { return false }
            index += 1
            return true
        }
    }
}

// MARK: - Writing

extension NewtonsoftJSON {
    /// The document in Newtonsoft's `Formatting.Indented` style as Skyve writes it on this
    /// Mac: two-space indent, CRLF line endings, `"key": value`, empty containers as `{}` and
    /// `[]`, UTF-8 without a byte-order mark and no trailing newline.
    var indentedBytes: [UInt8] {
        var output: [UInt8] = []
        write(to: &output, depth: 0)
        return output
    }

    private func write(to output: inout [UInt8], depth: Int) {
        switch self {
        case .object(let members):
            writeContainer(members, open: "{", close: "}", to: &output, depth: depth) { member, output in
                Self.writeLexeme(member.key, to: &output)
                output.append(contentsOf: ": ".utf8)
                member.value.write(to: &output, depth: depth + 1)
            }
        case .array(let elements):
            writeContainer(elements, open: "[", close: "]", to: &output, depth: depth) { element, output in
                element.write(to: &output, depth: depth + 1)
            }
        case .string(let lexeme): Self.writeLexeme(lexeme, to: &output)
        case .number(let lexeme): output.append(contentsOf: lexeme.utf8)
        case .bool(let value): output.append(contentsOf: (value ? "true" : "false").utf8)
        case .null: output.append(contentsOf: "null".utf8)
        }
    }

    private func writeContainer<Element>(
        _ elements: [Element],
        open: Unicode.Scalar,
        close: Unicode.Scalar,
        to output: inout [UInt8],
        depth: Int,
        writeElement: (Element, inout [UInt8]) -> Void
    ) {
        output.append(UInt8(ascii: open))
        guard !elements.isEmpty else {
            output.append(UInt8(ascii: close))
            return
        }
        for (position, element) in elements.enumerated() {
            if position > 0 { output.append(UInt8(ascii: ",")) }
            Self.newline(to: &output, depth: depth + 1)
            writeElement(element, &output)
        }
        Self.newline(to: &output, depth: depth)
        output.append(UInt8(ascii: close))
    }

    private static func newline(to output: inout [UInt8], depth: Int) {
        output.append(contentsOf: [0x0D, 0x0A])
        output.append(contentsOf: repeatElement(UInt8(ascii: " "), count: depth * 2))
    }

    private static func writeLexeme(_ lexeme: Lexeme, to output: inout [UInt8]) {
        output.append(UInt8(ascii: "\""))
        output.append(contentsOf: lexeme.raw.utf8)
        output.append(UInt8(ascii: "\""))
    }
}
