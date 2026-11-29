import Foundation

/// The app names in Steam's binary app cache, `appcache/appinfo.vdf`.
///
/// The file is a header, then one entry per app, then, from version 29, a string table:
///
/// - header: a magic number whose low byte is the version (`0x07564428` is 28, `0x07564429` is 29),
///   the universe, and in version 29 the string table's offset as a 64-bit number;
/// - entry: app id, the size of the rest of the entry, info state, last updated, PICS token
///   (8 bytes), SHA-1 (20), change number, binary SHA-1 (20), then binary key-values; an app
///   id of 0 ends the list;
/// - binary key-values: a type byte (0 section, 1 string, 2 int32, 7 uint64, 8 end), then the
///   key, which version 29 gives as an int32 index into the string table and version 28 as a
///   null-terminated string;
/// - string table: a count, then null-terminated strings.
///
/// Only `appinfo` → `common` → `name` is read, and only for the apps asked for. An app whose
/// key-values can't be read is skipped; the others still give their names.
struct SteamAppInfo {
    var names: [UInt32: String] = [:]

    struct Malformed: Error {}

    init(data: Data, apps: Set<UInt32>) throws(Malformed) {
        var reader = Reader(bytes: [UInt8](data))
        let magic = try reader.uint32()
        guard magic & 0xFFFF_FF00 == 0x0756_4400 else { throw Malformed() }
        let version = magic & 0xFF
        guard version == 0x28 || version == 0x29 else { throw Malformed() }
        _ = try reader.uint32() // universe
        var strings: [String]?
        if version == 0x29 {
            var start = reader
            guard let offset = Int(exactly: try reader.uint64()) else { throw Malformed() }
            start.offset = offset
            let count = Int(try start.uint32())
            guard count <= start.remaining else { throw Malformed() }
            var table = start
            var list: [String] = []
            for _ in 0..<count { list.append(try table.cString()) }
            strings = list
        }

        while true {
            let app = try reader.uint32()
            if app == 0 { break }
            let size = Int(try reader.uint32())
            guard size <= reader.remaining else { throw Malformed() }
            let next = reader.offset + size
            if apps.contains(app) {
                var entry = reader
                entry.offset += 4 + 4 + 8 + 20 + 4 + 20
                if let keyValues = try? entry.section(strings: strings),
                   case .section(let appInfo)? = keyValues["appinfo"],
                   case .section(let common)? = appInfo["common"],
                   case .string(let name)? = common["name"]
                {
                    names[app] = name
                }
            }
            reader.offset = next
        }
    }

    enum Value {
        case string(String)
        case section([String: Value])
        case number
    }

    struct Reader {
        let bytes: [UInt8]
        var offset = 0

        var remaining: Int { bytes.count - offset }

        mutating func byte() throws(Malformed) -> UInt8 {
            guard offset < bytes.count else { throw Malformed() }
            defer { offset += 1 }
            return bytes[offset]
        }

        mutating func uint32() throws(Malformed) -> UInt32 {
            try integer(UInt32.self)
        }

        mutating func uint64() throws(Malformed) -> UInt64 {
            try integer(UInt64.self)
        }

        private mutating func integer<Value: FixedWidthInteger>(_: Value.Type) throws(Malformed) -> Value {
            let size = MemoryLayout<Value>.size
            guard offset >= 0, size <= remaining else { throw Malformed() }
            defer { offset += size }
            return bytes[offset..<offset + size].reversed().reduce(Value.zero) { $0 << 8 | Value($1) }
        }

        mutating func cString() throws(Malformed) -> String {
            guard offset >= 0, let end = bytes[offset...].firstIndex(of: 0) else { throw Malformed() }
            defer { offset = end + 1 }
            return String(decoding: bytes[offset..<end], as: UTF8.self)
        }

        /// A null-terminated UTF-16 little-endian string.
        mutating func wideString() throws(Malformed) -> String {
            var units: [UInt16] = []
            while true {
                let low = try byte()
                let high = try byte()
                let unit = UInt16(high) << 8 | UInt16(low)
                if unit == 0 { return String(decoding: units, as: UTF16.self) }
                units.append(unit)
            }
        }

        /// A section's entries, up to and including its end byte.
        mutating func section(strings: [String]?) throws(Malformed) -> [String: Value] {
            var entries: [String: Value] = [:]
            while true {
                let type = try byte()
                if type == 8 { return entries }
                let key: String
                if let strings {
                    let index = Int(try uint32())
                    guard strings.indices.contains(index) else { throw Malformed() }
                    key = strings[index]
                } else {
                    key = try cString()
                }
                switch type {
                case 0: entries[key] = .section(try section(strings: strings))
                case 1: entries[key] = .string(try cString())
                case 5: entries[key] = .string(try wideString())
                case 2, 3, 4, 6: offset += 4; entries[key] = .number
                case 7, 10: offset += 8; entries[key] = .number
                default: throw Malformed()
                }
                guard offset <= bytes.count else { throw Malformed() }
            }
        }
    }
}
