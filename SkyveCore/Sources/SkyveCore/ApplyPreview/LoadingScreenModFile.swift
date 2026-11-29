import Foundation

/// `LoadingScreenModRevisited.xml`, which Loading Screen Mod writes in the **Game data
/// folder**. An **Apply** copies the playset's four settings into it.
///
/// When a setting changes, the file is written as Skyve's serializer writes it: CRLF line
/// endings, no namespaces, Skyve's five settings first (`loadEnabled`, `loadUsed`,
/// `skipPrefabs`, `skipFile` unless the playset has none, `reportDir`), then every other
/// element in the order Loading Screen Mod wrote it. When none changes, the bytes stay as they
/// are. A file that isn't well-formed XML with Loading Screen Mod's root isn't written at all.
struct LoadingScreenModFile {
    private var settings: [String: String]
    /// The elements Skyve doesn't know, in file order: a text value, or the element's own XML
    /// when it has attributes or child elements, so nothing in it is lost.
    private var others: [Element]

    private enum Element {
        case text(name: String, value: String)
        case xml(String)
    }

    init?(data: Data) {
        guard let document = try? XMLDocument(data: data, options: [.nodePreserveWhitespace]),
            let root = document.rootElement(), root.name == Self.rootName
        else { return nil }
        settings = [:]
        others = []
        for element in root.children?.compactMap({ $0 as? XMLElement }) ?? [] {
            let name = element.name ?? ""
            let value = element.stringValue ?? ""
            if Self.settingNames.contains(name) {
                if settings[name] == nil { settings[name] = value }
            } else if (element.attributes ?? []).isEmpty, !(element.children ?? []).contains(where: { $0.kind == .element }) {
                others.append(.text(name: name, value: value))
            } else {
                others.append(.xml(element.xmlString))
            }
        }
    }

    /// Copies the playset's settings in, as Skyve assigns them: a skip file of `nil` leaves the
    /// `skipFile` element out. Returns the settings that change.
    mutating func copy(_ playset: LoadingScreenModSettings) -> [EntryChange] {
        let values: [(String, String?)] = [
            ("loadEnabled", String(playset.loadEnabled)),
            ("loadUsed", String(playset.loadUsed)),
            ("skipPrefabs", String(playset.useSkipFile)),
            ("skipFile", playset.skipFile),
        ]
        var changes: [EntryChange] = []
        for (name, value) in values where settings[name] != value {
            changes.append(EntryChange(key: name, before: settings[name], after: value))
            settings[name] = value
        }
        return changes
    }

    /// The file as Skyve's serializer writes it.
    var data: Data {
        // The defaults Skyve's settings class gives a setting the file doesn't have.
        let typed: [(String, String?)] = [
            ("loadEnabled", settings["loadEnabled"] ?? "true"),
            ("loadUsed", settings["loadUsed"] ?? "true"),
            ("skipPrefabs", settings["skipPrefabs"] ?? "false"),
            ("skipFile", settings["skipFile"]),
            ("reportDir", settings["reportDir"] ?? ""),
        ]
        let elements = typed.compactMap { name, value in value.map { Element.text(name: name, value: $0) } } + others
        let lines = [#"<?xml version="1.0" encoding="utf-8"?>"#, "<\(Self.rootName)>"]
            + elements.map { element in
                switch element {
                case .text(let name, let value): value.isEmpty ? "  <\(name) />" : "  <\(name)>\(Self.escaped(value))</\(name)>"
                case .xml(let xml): "  \(xml)"
                }
            }
            + ["</\(Self.rootName)>"]
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    private static let rootName = "LoadingScreenModRevisited"
    private static let settingNames: Set<String> = ["loadEnabled", "loadUsed", "skipPrefabs", "skipFile", "reportDir"]

    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }
}
