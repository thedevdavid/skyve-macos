import Foundation

/// An XML element as .NET `XmlSerializer` writes the Skyve config files: either a leaf with
/// text, or a container of child elements. No attributes, no namespaces.
package struct SerializedXML: Sendable, Equatable {
    package var name: String
    package var text: String
    package var children: [SerializedXML]

    package static func leaf(_ name: String, _ text: String) -> SerializedXML {
        SerializedXML(name: name, text: text, children: [])
    }

    package static func container(_ name: String, _ children: [SerializedXML]) -> SerializedXML {
        SerializedXML(name: name, text: "", children: children)
    }

    package func child(named name: String) -> SerializedXML? {
        children.first { $0.name == name }
    }

    package func children(named name: String) -> [SerializedXML] {
        children.filter { $0.name == name }
    }

    // MARK: Writing

    /// The document as Skyve writes it: UTF-8 with no byte-order mark, the `utf-8`
    /// declaration, two-space indent, the given line ending between lines, and no trailing
    /// newline. An element with no content is written as `<Name />`.
    package func document(lineEnding: LineEnding) -> Data {
        var lines = [#"<?xml version="1.0" encoding="utf-8"?>"#]
        append(to: &lines, depth: 0)
        return Data(lines.joined(separator: lineEnding.rawValue).utf8)
    }

    private func append(to lines: inout [String], depth: Int) {
        let indent = String(repeating: "  ", count: depth)
        if !children.isEmpty {
            lines.append("\(indent)<\(name)>")
            for child in children {
                child.append(to: &lines, depth: depth + 1)
            }
            lines.append("\(indent)</\(name)>")
        } else if text.isEmpty {
            lines.append("\(indent)<\(name) />")
        } else {
            lines.append("\(indent)<\(name)>\(Self.escaped(text))</\(name)>")
        }
    }

    /// The escaping `XmlTextWriter` applies to element text.
    private static func escaped(_ text: String) -> String {
        text.replacing("&", with: "&amp;")
            .replacing("<", with: "&lt;")
            .replacing(">", with: "&gt;")
    }

    // MARK: Reading

    package init(document data: Data) throws(SerializedXMLError) {
        let builder = TreeBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        guard parser.parse(), let root = builder.root else {
            throw SerializedXMLError(
                line: parser.lineNumber,
                reason: parser.parserError?.localizedDescription ?? "it has no root element"
            )
        }
        self = root
    }

    private init(name: String, text: String, children: [SerializedXML]) {
        self.name = name
        self.text = text
        self.children = children
    }

    private final class TreeBuilder: NSObject, XMLParserDelegate {
        var stack: [SerializedXML] = []
        var root: SerializedXML?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            stack.append(SerializedXML(name: name, text: "", children: []))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard var element = stack.popLast() else { return }
            if !element.children.isEmpty {
                element.text = ""
            }
            if stack.isEmpty {
                root = element
            } else {
                stack[stack.count - 1].children.append(element)
            }
        }
    }
}

/// Why an XML file could not be read.
package struct SerializedXMLError: Error, Equatable, CustomStringConvertible {
    package var line: Int
    package var reason: String

    package var description: String { "it is not valid XML at line \(line): \(reason)" }
}

/// The line ending a text file is written with.
package enum LineEnding: String, Sendable {
    case crlf = "\r\n"
    case lf = "\n"

    /// The line ending an existing file uses, judged by its first line break. A file with no
    /// line break gets CRLF, as Skyve writes. A file with mixed endings can't round-trip and is
    /// reported as rewritten.
    package static func used(in data: Data) -> LineEnding {
        let bytes = [UInt8](data)
        guard let newline = bytes.firstIndex(of: 0x0A) else { return .crlf }
        return newline > 0 && bytes[newline - 1] == 0x0D ? .crlf : .lf
    }
}
