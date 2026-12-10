import Foundation

/// What the core reads from a .NET DLL: its assembly name and version, and whether it holds
/// a type that implements the game's `ICities.IUserMod`.
///
/// It is a minimal ECMA-335 reader over the PE file's bytes: PE headers, the CLI header, the
/// metadata root, and the `#~` table stream. Nothing is loaded or executed. Any file it cannot
/// follow, such as a truncated or non-.NET file, gives `nil`. It also reads one embedded
/// resource by name, for Cupertino's **Fix catalog**.
struct AssemblyMetadata: Sendable, Equatable {
    var name: String
    var version: AssemblyVersion
    var implementsUserMod: Bool

    init(name: String, version: AssemblyVersion, implementsUserMod: Bool) {
        self.name = name
        self.version = version
        self.implementsUserMod = implementsUserMod
    }

    init?(contentsOf url: URL) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        self.init(data)
    }

    init?(_ data: Data) {
        let reader = MetadataReader(bytes: data)
        guard let metadata = try? reader.read() else { return nil }
        self = metadata
    }

    /// The bytes of the resource named `name` that the DLL at `url` embeds, read the same way:
    /// nothing is loaded. `nil` when the file can't be followed or has no such resource.
    static func embeddedResource(named name: String, contentsOf url: URL) -> Data? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return try? MetadataReader(bytes: data).embeddedResource(named: name)
    }
}

private struct MetadataError: Error {}

/// Bounds-checked little-endian reads over a byte buffer.
private struct ByteView {
    let bytes: Data

    func u8(_ offset: Int) throws -> UInt8 {
        guard offset >= 0, offset < bytes.count else { throw MetadataError() }
        return bytes[bytes.startIndex + offset]
    }

    func u16(_ offset: Int) throws -> UInt16 {
        UInt16(try u8(offset)) | UInt16(try u8(offset + 1)) << 8
    }

    func u32(_ offset: Int) throws -> UInt32 {
        UInt32(try u16(offset)) | UInt32(try u16(offset + 2)) << 16
    }

    func index(_ offset: Int, wide: Bool) throws -> Int {
        wide ? Int(try u32(offset)) : Int(try u16(offset))
    }

    /// A NUL-terminated UTF-8 string starting at `offset`.
    func cString(_ offset: Int, limit: Int) throws -> String {
        var end = offset
        while try u8(end) != 0 {
            end += 1
            guard end < limit else { throw MetadataError() }
        }
        return String(decoding: bytes[(bytes.startIndex + offset)..<(bytes.startIndex + end)], as: UTF8.self)
    }
}

/// The metadata tables the reader needs, by their ECMA-335 numbers.
private enum Table: Int, CaseIterable {
    case module = 0x00, typeRef, typeDef, fieldPtr, field, methodPtr, methodDef, paramPtr, param, interfaceImpl
    case memberRef, constant, customAttribute, fieldMarshal, declSecurity, classLayout, fieldLayout, standAloneSig
    case eventMap, eventPtr, event, propertyMap, propertyPtr, property, methodSemantics, methodImpl, moduleRef
    case typeSpec, implMap, fieldRVA, encLog, encMap, assembly, assemblyProcessor, assemblyOS, assemblyRef
    case assemblyRefProcessor, assemblyRefOS, file, exportedType, manifestResource, nestedClass, genericParam
    case methodSpec, genericParamConstraint
}

/// One column of a table row.
private enum Column {
    case fixed(Int)
    case string, guid, blob
    case table(Table)
    case coded([Table?])
}

private struct MetadataReader {
    let view: ByteView

    init(bytes: Data) {
        view = ByteView(bytes: bytes)
    }

    func read() throws -> AssemblyMetadata {
        let (layout, strings) = try tables(at: try cliHeader())

        let assemblyRow = try layout.rowOffset(.assembly, row: 1)
        let version = AssemblyVersion(
            major: try view.u16(assemblyRow + 4),
            minor: try view.u16(assemblyRow + 6),
            build: try view.u16(assemblyRow + 8),
            revision: try view.u16(assemblyRow + 10)
        )
        let nameIndex = try layout.read(.assembly, row: 1, column: 7)
        let name = try string(nameIndex, in: strings)

        return AssemblyMetadata(name: name, version: version, implementsUserMod: try implementsUserMod(layout, strings: strings))
    }

    /// Whether any `InterfaceImpl` row names the `TypeRef` `ICities.IUserMod`.
    private func implementsUserMod(_ layout: TableLayout, strings: Range<Int>) throws -> Bool {
        let rows = layout.rowCounts[Table.interfaceImpl.rawValue]
        guard rows > 0 else { return false }
        for row in 1...rows {
            let interface = try layout.read(.interfaceImpl, row: row, column: 1)
            // TypeDefOrRef: two tag bits, tag 1 is TypeRef.
            guard interface & 0b11 == 1 else { continue }
            let typeRef = interface >> 2
            guard typeRef >= 1, typeRef <= layout.rowCounts[Table.typeRef.rawValue] else { continue }
            let name = try string(try layout.read(.typeRef, row: typeRef, column: 1), in: strings)
            let namespace = try string(try layout.read(.typeRef, row: typeRef, column: 2), in: strings)
            if name == "IUserMod", namespace == "ICities" { return true }
        }
        return false
    }

    /// The bytes of the `ManifestResource` row named `name` that this file holds itself (its
    /// Implementation is 0): a 4-byte length and the data, at the row's offset into the CLI
    /// header's resources.
    func embeddedResource(named name: String) throws -> Data? {
        let header = try cliHeader()
        let (layout, strings) = try tables(at: header)
        let rows = layout.rowCounts[Table.manifestResource.rawValue]
        guard rows > 0 else { return nil }
        for row in 1...rows {
            guard try string(try layout.read(.manifestResource, row: row, column: 2), in: strings) == name,
                try layout.read(.manifestResource, row: row, column: 3) == 0
            else { continue }
            let resources = try header.offset(ofRVA: Int(try view.u32(header.offset + 24)))
            let resourcesSize = Int(try view.u32(header.offset + 28))
            let relative = try layout.read(.manifestResource, row: row, column: 0)
            let length = Int(try view.u32(resources + relative))
            let start = resources + relative + 4
            guard relative + 4 + length <= resourcesSize, start + length <= view.bytes.count else { throw MetadataError() }
            return view.bytes.subdata(in: (view.bytes.startIndex + start)..<(view.bytes.startIndex + start + length))
        }
        return nil
    }

    private func string(_ index: Int, in heap: Range<Int>) throws -> String {
        guard index < heap.count else { throw MetadataError() }
        return try view.cString(heap.lowerBound + index, limit: heap.upperBound)
    }

    /// The `#~` table layout and the `#Strings` heap of the metadata the CLI header points to.
    private func tables(at header: CLIHeader) throws -> (TableLayout, strings: Range<Int>) {
        let root = try header.offset(ofRVA: Int(try view.u32(header.offset + 8)))
        let streams = try self.streams(at: root)
        guard let tables = streams["#~"] ?? streams["#-"], let strings = streams["#Strings"] else { throw MetadataError() }
        return (try TableLayout(view: view, stream: tables), strings)
    }

    // MARK: PE

    /// The CLI header, found through the PE headers, with the sections that map its RVAs.
    private func cliHeader() throws -> CLIHeader {
        guard try view.u16(0) == 0x5A4D else { throw MetadataError() } // "MZ"
        let pe = Int(try view.u32(0x3C))
        guard try view.u32(pe) == 0x0000_4550 else { throw MetadataError() } // "PE\0\0"
        let coff = pe + 4
        let sectionCount = Int(try view.u16(coff + 2))
        let optionalSize = Int(try view.u16(coff + 16))
        let optional = coff + 20

        let directories: Int
        switch try view.u16(optional) {
        case 0x10B: directories = optional + 96 // PE32
        case 0x20B: directories = optional + 112 // PE32+
        default: throw MetadataError()
        }
        let cliDirectory = directories + 14 * 8
        guard cliDirectory + 8 <= optional + optionalSize else { throw MetadataError() }

        let sections = try (0..<sectionCount).map { index in
            let header = optional + optionalSize + index * 40
            return CLIHeader.Section(
                virtualAddress: Int(try view.u32(header + 12)),
                virtualSize: Int(try view.u32(header + 8)),
                rawSize: Int(try view.u32(header + 16)),
                rawPointer: Int(try view.u32(header + 20))
            )
        }
        var header = CLIHeader(offset: 0, sections: sections)
        header.offset = try header.offset(ofRVA: Int(try view.u32(cliDirectory)))
        return header
    }

    /// The metadata streams by name, as byte ranges in the file.
    private func streams(at root: Int) throws -> [String: Range<Int>] {
        guard try view.u32(root) == 0x424A_5342 else { throw MetadataError() } // "BSJB"
        let versionLength = Int(try view.u32(root + 12))
        var header = root + 16 + versionLength + 2
        let count = Int(try view.u16(header))
        header += 2

        var streams: [String: Range<Int>] = [:]
        for _ in 0..<count {
            let offset = root + Int(try view.u32(header))
            let size = Int(try view.u32(header + 4))
            let name = try view.cString(header + 8, limit: header + 8 + 32)
            guard offset + size <= view.bytes.count else { throw MetadataError() }
            streams[name] = offset..<(offset + size)
            header += 8 + ((name.utf8.count + 4) & ~3)
        }
        return streams
    }
}

/// The CLI header's file offset, and the PE sections that turn its RVAs into file offsets.
private struct CLIHeader {
    struct Section {
        var virtualAddress: Int
        var virtualSize: Int
        var rawSize: Int
        var rawPointer: Int
    }

    var offset: Int
    let sections: [Section]

    func offset(ofRVA rva: Int) throws -> Int {
        for section in sections {
            let size = max(section.virtualSize, section.rawSize)
            if rva >= section.virtualAddress, rva < section.virtualAddress + size {
                return rva - section.virtualAddress + section.rawPointer
            }
        }
        throw MetadataError()
    }
}

/// Where each table's rows sit in the `#~` stream, and how wide each column is.
private struct TableLayout {
    let view: ByteView
    let rowCounts: [Int]
    private let starts: [Int]
    private let columns: [[(offset: Int, width: Int)]]

    init(view: ByteView, stream: Range<Int>) throws {
        self.view = view
        let heapSizes = try view.u8(stream.lowerBound + 6)
        let valid = UInt64(try view.u32(stream.lowerBound + 8)) | UInt64(try view.u32(stream.lowerBound + 12)) << 32

        var counts = Array(repeating: 0, count: 64)
        var cursor = stream.lowerBound + 24
        for table in 0..<64 where valid & (1 << UInt64(table)) != 0 {
            counts[table] = Int(try view.u32(cursor))
            cursor += 4
        }
        if heapSizes & 0x40 != 0 { cursor += 4 } // an extra-data word follows the row counts
        rowCounts = counts

        let wideString = heapSizes & 0x01 != 0
        let wideGuid = heapSizes & 0x02 != 0
        let wideBlob = heapSizes & 0x04 != 0
        func width(_ column: Column) -> Int {
            switch column {
            case .fixed(let bytes):
                return bytes
            case .string:
                return wideString ? 4 : 2
            case .guid:
                return wideGuid ? 4 : 2
            case .blob:
                return wideBlob ? 4 : 2
            case .table(let table):
                return counts[table.rawValue] > 0xFFFF ? 4 : 2
            case .coded(let tables):
                let tagBits = Int.bitWidth - (tables.count - 1).leadingZeroBitCount
                let largest = tables.map { $0.map { counts[$0.rawValue] } ?? 0 }.max() ?? 0
                return largest >= 1 << (16 - tagBits) ? 4 : 2
            }
        }

        var starts: [Int] = []
        var columns: [[(offset: Int, width: Int)]] = []
        for table in Table.allCases {
            var offset = 0
            let widths = Self.schema(table).map(width)
            columns.append(widths.map { width in
                defer { offset += width }
                return (offset, width)
            })
            starts.append(cursor)
            cursor += offset * counts[table.rawValue]
        }
        guard cursor <= stream.upperBound else { throw MetadataError() }
        self.starts = starts
        self.columns = columns
    }

    func rowOffset(_ table: Table, row: Int) throws -> Int {
        guard row >= 1, row <= rowCounts[table.rawValue] else { throw MetadataError() }
        let rowSize = columns[table.rawValue].reduce(0) { $0 + $1.width }
        return starts[table.rawValue] + (row - 1) * rowSize
    }

    func read(_ table: Table, row: Int, column: Int) throws -> Int {
        let cell = columns[table.rawValue][column]
        return try view.index(try rowOffset(table, row: row) + cell.offset, wide: cell.width == 4)
    }

    // MARK: Schema (ECMA-335 §II.22)

    private static let typeDefOrRef: [Table?] = [.typeDef, .typeRef, .typeSpec]
    private static let hasConstant: [Table?] = [.field, .param, .property]
    private static let hasCustomAttribute: [Table?] = [
        .methodDef, .field, .typeRef, .typeDef, .param, .interfaceImpl, .memberRef, .module, .declSecurity, .property,
        .event, .standAloneSig, .moduleRef, .typeSpec, .assembly, .assemblyRef, .file, .exportedType, .manifestResource,
        .genericParam, .genericParamConstraint, .methodSpec,
    ]
    private static let hasFieldMarshal: [Table?] = [.field, .param]
    private static let hasDeclSecurity: [Table?] = [.typeDef, .methodDef, .assembly]
    private static let memberRefParent: [Table?] = [.typeDef, .typeRef, .moduleRef, .methodDef, .typeSpec]
    private static let hasSemantics: [Table?] = [.event, .property]
    private static let methodDefOrRef: [Table?] = [.methodDef, .memberRef]
    private static let memberForwarded: [Table?] = [.field, .methodDef]
    private static let implementation: [Table?] = [.file, .assemblyRef, .exportedType]
    private static let customAttributeType: [Table?] = [nil, nil, .methodDef, .memberRef, nil]
    private static let resolutionScope: [Table?] = [.module, .moduleRef, .assemblyRef, .typeRef]
    private static let typeOrMethodDef: [Table?] = [.typeDef, .methodDef]

    private static func schema(_ table: Table) -> [Column] {
        switch table {
        case .module: [.fixed(2), .string, .guid, .guid, .guid]
        case .typeRef: [.coded(resolutionScope), .string, .string]
        case .typeDef: [.fixed(4), .string, .string, .coded(typeDefOrRef), .table(.field), .table(.methodDef)]
        case .fieldPtr: [.table(.field)]
        case .field: [.fixed(2), .string, .blob]
        case .methodPtr: [.table(.methodDef)]
        case .methodDef: [.fixed(4), .fixed(2), .fixed(2), .string, .blob, .table(.param)]
        case .paramPtr: [.table(.param)]
        case .param: [.fixed(2), .fixed(2), .string]
        case .interfaceImpl: [.table(.typeDef), .coded(typeDefOrRef)]
        case .memberRef: [.coded(memberRefParent), .string, .blob]
        case .constant: [.fixed(2), .coded(hasConstant), .blob]
        case .customAttribute: [.coded(hasCustomAttribute), .coded(customAttributeType), .blob]
        case .fieldMarshal: [.coded(hasFieldMarshal), .blob]
        case .declSecurity: [.fixed(2), .coded(hasDeclSecurity), .blob]
        case .classLayout: [.fixed(2), .fixed(4), .table(.typeDef)]
        case .fieldLayout: [.fixed(4), .table(.field)]
        case .standAloneSig: [.blob]
        case .eventMap: [.table(.typeDef), .table(.event)]
        case .eventPtr: [.table(.event)]
        case .event: [.fixed(2), .string, .coded(typeDefOrRef)]
        case .propertyMap: [.table(.typeDef), .table(.property)]
        case .propertyPtr: [.table(.property)]
        case .property: [.fixed(2), .string, .blob]
        case .methodSemantics: [.fixed(2), .table(.methodDef), .coded(hasSemantics)]
        case .methodImpl: [.table(.typeDef), .coded(methodDefOrRef), .coded(methodDefOrRef)]
        case .moduleRef: [.string]
        case .typeSpec: [.blob]
        case .implMap: [.fixed(2), .coded(memberForwarded), .string, .table(.moduleRef)]
        case .fieldRVA: [.fixed(4), .table(.field)]
        case .encLog: [.fixed(4), .fixed(4)]
        case .encMap: [.fixed(4)]
        case .assembly: [.fixed(4), .fixed(2), .fixed(2), .fixed(2), .fixed(2), .fixed(4), .blob, .string, .string]
        case .assemblyProcessor: [.fixed(4)]
        case .assemblyOS: [.fixed(4), .fixed(4), .fixed(4)]
        case .assemblyRef: [.fixed(2), .fixed(2), .fixed(2), .fixed(2), .fixed(4), .blob, .string, .string, .blob]
        case .assemblyRefProcessor: [.fixed(4), .table(.assemblyRef)]
        case .assemblyRefOS: [.fixed(4), .fixed(4), .fixed(4), .table(.assemblyRef)]
        case .file: [.fixed(4), .string, .blob]
        case .exportedType: [.fixed(4), .fixed(4), .string, .string, .coded(implementation)]
        case .manifestResource: [.fixed(4), .fixed(4), .string, .coded(implementation)]
        case .nestedClass: [.table(.typeDef), .table(.typeDef)]
        case .genericParam: [.fixed(2), .fixed(2), .coded(typeOrMethodDef), .string]
        case .methodSpec: [.coded(methodDefOrRef), .blob]
        case .genericParamConstraint: [.table(.genericParam), .coded(typeDefOrRef)]
        }
    }
}
