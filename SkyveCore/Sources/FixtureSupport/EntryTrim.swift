import Foundation

/// The Workshop items a capture keeps, and any other entries kept on purpose.
public struct ItemSet: Sendable, Equatable {
    /// The Workshop ids whose folders are copied and whose entries every trimmed file keeps.
    public var workshopIDs: Set<String>
    /// Entries kept besides the item set, such as an exclusion for an item that isn't copied.
    public var keptEntries: [KeptEntry]

    public init(workshopIDs: Set<String>, keptEntries: [KeptEntry] = []) {
        self.workshopIDs = workshopIDs
        self.keptEntries = keptEntries
    }
}

/// An entry kept in one trimmed file because its text contains ``text``.
public struct KeptEntry: Sendable, Equatable {
    public var file: TrimmedFile
    public var text: String

    public init(file: TrimmedFile, text: String) {
        self.file = file
        self.text = text
    }

    /// Reads `<file>=<text>`, such as `AssetConfig.xml=/3810000000/`. `nil` when the file is
    /// not a trimmed one or the text is missing.
    public init?(argument: String) {
        guard let separator = argument.firstIndex(of: "="),
              let file = TrimmedFile(rawValue: String(argument[..<separator])),
              argument.index(after: separator) < argument.endIndex
        else { return nil }
        self.init(file: file, text: String(argument[argument.index(after: separator)...]))
    }
}

/// A captured file that is trimmed to the ``ItemSet`` by deleting whole entries.
///
/// Every byte of a kept entry, and everything outside the entries, stays as written, including
/// each line's CRLF or LF ending. The one exception is a JSON file: when its last array element
/// or object member is removed, the comma after the one before it goes too, so the JSON stays
/// valid.
///
/// `DlcConfig.xml` lists DLCs, not Workshop items, so it is copied whole.
public enum TrimmedFile: String, CaseIterable, Sendable {
    /// The **Workshop record**: one block per item, in each of its sections.
    case workshopRecord = "appworkshop_255710.acf"
    /// Skyve's asset names: one `<Asset>` per asset.
    case assetInfoCache = "AssetInfoCache.xml"
    /// One `<SavedModInfo>` per mod. Game mods and local mods are kept too.
    case modConfig = "ModConfig.xml"
    /// One `<string>` line per excluded asset.
    case assetConfig = "AssetConfig.xml"
    /// A playset's `Assets` and `Mods` elements. Game mods and local mods are kept too.
    case playset = "playsets"
    /// The **Companion mod**'s list of subscribed items: one Workshop id per line.
    case subscriptionList = "SubscriptionList.txt"
    /// Wine Skyve's compatibility catalogue: one element per package in `Packages`, and one per
    /// author in `Authors`. An author is kept when a kept package names it.
    case compatibilityCatalogue = "CompatibilityDataCache.json"
    /// Wine Skyve's cache of public Steam data: one member per Workshop item.
    case steamModsCache = "SteamModsCache.json"

    /// The bytes with every entry outside the item set removed.
    public func trim(_ data: Data, to items: ItemSet) -> Data {
        trimmed(data, to: items).data
    }

    /// The trimmed bytes, and whether any entry was found at all. A file with no entries is
    /// in a shape the trim doesn't know, and is returned whole.
    func trimmed(_ data: Data, to items: ItemSet) -> (data: Data, foundEntries: Bool) {
        let lines = Line.split(data)
        let keptTexts = items.keptEntries.filter { $0.file == self }.map(\.text)
        var pieces: [(lines: ArraySlice<Line>, isEntry: Bool)] = []
        var index = 0
        while index < lines.count {
            guard let end = entryEnd(startingAt: index, in: lines) else {
                pieces.append((lines[index...index], false))
                index += 1
                continue
            }
            pieces.append((lines[index...end], true))
            index = end + 1
        }
        func isKept(_ entry: ArraySlice<Line>) -> Bool {
            let text = entry.map(\.text).joined()
            return isInItemSet(text, firstLine: entry.first?.text ?? "", items: items) || keptTexts.contains(where: text.contains)
        }
        let keptAuthors = self == .compatibilityCatalogue
            ? Set(pieces.filter { $0.isEntry && isKept($0.lines) }.flatMap { piece in
                piece.lines.map(\.text).joined().matches(of: Self.authorReference).map { String($0.output.1) }
            })
            : []
        var kept: [Line] = []
        for piece in pieces {
            if !piece.isEntry || isKept(piece.lines) || Self.isAuthor(piece.lines, in: keptAuthors) {
                kept += piece.lines
            }
        }
        if [.playset, .compatibilityCatalogue, .steamModsCache].contains(self) {
            Self.dropCommasBeforeJSONEnds(in: &kept)
        }
        return (Data(kept.flatMap(\.bytes)), pieces.contains { $0.isEntry })
    }

    /// A catalogue package's author, as in `"AuthorId": 76561197960265728,`.
    private static var authorReference: Regex<(Substring, Substring)> { /"AuthorId": (\d+),/ }

    /// Whether a catalogue entry is an author whose Steam id is in `authors`.
    private static func isAuthor(_ entry: ArraySlice<Line>, in authors: Set<String>) -> Bool {
        guard !authors.isEmpty else { return false }
        let text = entry.map(\.text).joined()
        guard text.contains("\"Retired\":"), let id = text.firstMatch(of: /"SteamId": (\d+),/)?.output.1 else { return false }
        return authors.contains(String(id))
    }

    // MARK: Entries

    /// The index of the last line of the entry that starts at `start`, or `nil` when no entry
    /// starts there.
    private func entryEnd(startingAt start: Int, in lines: [Line]) -> Int? {
        let first = lines[start].content
        switch self {
        case .workshopRecord:
            guard let match = first.wholeMatch(of: /(\s+)"\d+"/), start + 1 < lines.count,
                  lines[start + 1].content == match.output.1 + "{"
            else { return nil }
            return lines.indices.dropFirst(start + 2).first { lines[$0].content == match.output.1 + "}" }
        case .assetInfoCache:
            return block(from: start, in: lines, opening: "<Asset>", closing: "</Asset>")
        case .modConfig:
            return block(from: start, in: lines, opening: "<SavedModInfo>", closing: "</SavedModInfo>")
        case .assetConfig:
            let line = lines[start].trimmedContent
            return line.hasPrefix("<string>") && line.hasSuffix("</string>") ? start : nil
        case .playset, .compatibilityCatalogue:
            guard first == "    {" else { return nil }
            return lines.indices.dropFirst(start + 1).first { ["    }", "    },"].contains(lines[$0].content) }
        case .subscriptionList:
            return !first.isEmpty && first.allSatisfy { $0.isASCII && $0.isNumber } ? start : nil
        case .steamModsCache:
            guard first.wholeMatch(of: #/  "\d+": \{/#) != nil else { return nil }
            return lines.indices.dropFirst(start + 1).first { ["  }", "  },"].contains(lines[$0].content) }
        }
    }

    private func block(from start: Int, in lines: [Line], opening: String, closing: String) -> Int? {
        guard lines[start].trimmedContent == opening else { return nil }
        return lines.indices.dropFirst(start + 1).first { lines[$0].trimmedContent == closing }
    }

    private func isInItemSet(_ entry: String, firstLine: String, items: ItemSet) -> Bool {
        switch self {
        case .workshopRecord, .subscriptionList, .steamModsCache:
            return items.workshopIDs.contains(firstLine.filter(\.isNumber))
        case .compatibilityCatalogue:
            guard !entry.contains("\"Retired\":"), let id = entry.firstMatch(of: /"SteamId": (\d+),/)?.output.1 else { return false }
            return items.workshopIDs.contains(String(id))
        default:
            break
        }
        let referenced = entry.matches(of: /(?:255710|%WORKSHOP%)[\/\\]+(\d+)(?!\d)/).map { String($0.output.1) }
        if referenced.contains(where: items.workshopIDs.contains) {
            return true
        }
        guard [.modConfig, .playset].contains(self) else { return false }
        let path = entry.replacing("\\", with: "/").lowercased()
        return path.contains("/files/mods/") || path.contains("/addons/mods/")
    }

    /// Removes the comma after an element or member that the trim left last in its array or
    /// object.
    private static func dropCommasBeforeJSONEnds(in lines: inout [Line]) {
        for index in lines.indices.dropFirst() where lines[index].trimmedContent.hasPrefix("]") || lines[index].trimmedContent.hasPrefix("}") {
            let previous = lines[index - 1]
            guard previous.content.hasSuffix("},") else { continue }
            lines[index - 1] = previous.removingLastContentByte()
        }
    }
}

/// One line of a file: its bytes, ending included.
private struct Line {
    var bytes: [UInt8]

    /// The lines of a file, each keeping its own `\r\n` or `\n`. A last line without an
    /// ending is kept as it is.
    static func split(_ data: Data) -> [Line] {
        var lines: [Line] = []
        var current: [UInt8] = []
        for byte in data {
            current.append(byte)
            if byte == UInt8(ascii: "\n") {
                lines.append(Line(bytes: current))
                current = []
            }
        }
        if !current.isEmpty {
            lines.append(Line(bytes: current))
        }
        return lines
    }

    /// The whole line as text, ending included.
    var text: String { String(decoding: bytes, as: UTF8.self) }

    /// The line without its ending.
    var content: String { String(decoding: bytes[..<contentEnd], as: UTF8.self) }

    /// The line without its ending or its indent.
    var trimmedContent: Substring { content.trimmingPrefix(while: \.isWhitespace) }

    private var contentEnd: Int {
        var end = bytes.endIndex
        if end > 0, bytes[end - 1] == UInt8(ascii: "\n") { end -= 1 }
        if end > 0, bytes[end - 1] == UInt8(ascii: "\r") { end -= 1 }
        return end
    }

    func removingLastContentByte() -> Line {
        var bytes = bytes
        bytes.remove(at: contentEnd - 1)
        return Line(bytes: bytes)
    }
}
