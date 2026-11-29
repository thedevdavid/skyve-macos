import Foundation

/// A Colossal Order settings file, such as `userGameState.cgs`.
///
/// The binary `CGSF` format: the magic, a 16-bit version, then typed sections. Each section is
/// a 32-bit count followed by its entries, and every key and string is a .NET `BinaryWriter`
/// string (a 7-bit encoded byte count, then UTF-8).
///
/// - Versions 2 and 3 have five sections: int, bool, float, string and input key.
/// - Version 4, which the game writes on macOS today, adds a sixth section of 8-byte values
///   (keys such as `<hash>.timestamp` and `<hash>.update`).
///
/// Every entry is kept in file order with its exact bytes, so writing an unchanged file gives
/// identical bytes.
package struct SettingsFile: Sendable, Equatable {
    package struct Entry<Value: Sendable & Equatable>: Sendable, Equatable {
        package var key: SettingsString
        package var value: Value

        package init(key: SettingsString, value: Value) {
            self.key = key
            self.value = value
        }
    }

    package var version: UInt16
    package var ints: [Entry<Int32>] = []
    package var bools: [Entry<Bool>] = []
    /// Floats as their bit patterns, so every value, NaNs included, round-trips exactly.
    package var floats: [Entry<UInt32>] = []
    package var strings: [Entry<SettingsString>] = []
    package var inputKeys: [Entry<Int32>] = []
    /// The version 4 section of 8-byte values, kept as raw little-endian bits.
    package var longs: [Entry<UInt64>] = []

    package init(version: UInt16) {
        self.version = version
    }

    private static let magic: [UInt8] = Array("CGSF".utf8)

    /// The first version with the sixth, 8-byte section.
    private static let longsVersion: UInt16 = 4
    private static let supportedVersions: ClosedRange<UInt16> = 2...4

    // MARK: Reading

    package init(bytes data: Data) throws {
        var reader = ByteReader(bytes: [UInt8](data))
        guard Array(try reader.bytes(4)) == Self.magic else { throw SettingsFileError.notASettingsFile }
        version = try reader.uint16()
        guard Self.supportedVersions.contains(version) else { throw SettingsFileError.unsupportedVersion(version) }

        ints = try reader.section { try $0.int32() }
        bools = try reader.section { try $0.byte() != 0 }
        floats = try reader.section { try $0.uint32() }
        strings = try reader.section { try $0.string() }
        inputKeys = try reader.section { try $0.int32() }
        if version >= Self.longsVersion {
            longs = try reader.section { try $0.uint64() }
        }
        guard reader.isAtEnd else { throw SettingsFileError.trailingBytes(reader.remaining) }
    }

    // MARK: Writing

    /// The whole file, every entry in order.
    package var bytes: Data {
        var writer = ByteWriter()
        writer.append(Self.magic)
        writer.append(version)
        writer.section(ints) { $0.append($1) }
        writer.section(bools) { $0.append($1 ? UInt8(1) : UInt8(0)) }
        writer.section(floats) { $0.append($1) }
        writer.section(strings) { $0.append($1) }
        writer.section(inputKeys) { $0.append($1) }
        if version >= Self.longsVersion {
            writer.section(longs) { $0.append($1) }
        }
        return Data(writer.bytes)
    }

    // MARK: Lookup

    /// The bool stored under a key, or `nil` when there is none.
    package func bool(forKey key: String) -> Bool? {
        let wanted = SettingsString(key)
        return bools.first { $0.key == wanted }?.value
    }
}

/// A string in a settings file, kept as its exact UTF-8 bytes.
///
/// Comparing raw bytes, not `String`s, keeps two keys that are canonically equivalent but
/// spelled differently apart, as .NET does.
package struct SettingsString: Sendable, Hashable, CustomStringConvertible {
    package var utf8: [UInt8]

    package init(_ text: String) {
        utf8 = Array(text.utf8)
    }

    package init(utf8: [UInt8]) {
        self.utf8 = utf8
    }

    package var text: String { String(decoding: utf8, as: UTF8.self) }
    package var description: String { text }
}

/// Why a settings file could not be read.
package enum SettingsFileError: Error, Equatable, CustomStringConvertible {
    case notASettingsFile
    case unsupportedVersion(UInt16)
    case truncated
    case trailingBytes(Int)

    package var description: String {
        switch self {
        case .notASettingsFile: "it does not start with CGSF"
        case .unsupportedVersion(let version): "its version \(version) is not supported"
        case .truncated: "it ends in the middle of an entry"
        case .trailingBytes(let count): "it has \(count) unexpected bytes after its last section"
        }
    }
}

// MARK: - Binary reading and writing

private struct ByteReader {
    let bytes: [UInt8]
    var offset = 0

    var isAtEnd: Bool { offset == bytes.count }
    var remaining: Int { bytes.count - offset }

    mutating func bytes(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= remaining else { throw SettingsFileError.truncated }
        defer { offset += count }
        return bytes[offset..<offset + count]
    }

    mutating func byte() throws -> UInt8 {
        try bytes(1).first!
    }

    mutating func littleEndian<T: FixedWidthInteger>(_: T.Type) throws -> T {
        try bytes(MemoryLayout<T>.size).reversed().reduce(T.zero) { ($0 << 8) | T($1) }
    }

    mutating func uint16() throws -> UInt16 { try littleEndian(UInt16.self) }
    mutating func uint32() throws -> UInt32 { try littleEndian(UInt32.self) }
    mutating func uint64() throws -> UInt64 { try littleEndian(UInt64.self) }
    mutating func int32() throws -> Int32 { Int32(bitPattern: try uint32()) }

    /// A .NET `BinaryWriter` string: a 7-bit encoded byte count, then the bytes.
    mutating func string() throws -> SettingsString {
        var count = 0
        var shift = 0
        while true {
            guard shift < 35 else { throw SettingsFileError.truncated }
            let byte = try byte()
            count |= Int(byte & 0x7F) << shift
            shift += 7
            if byte < 0x80 { break }
        }
        return SettingsString(utf8: Array(try bytes(count)))
    }

    mutating func section<Value>(
        _ value: (inout ByteReader) throws -> Value
    ) throws -> [SettingsFile.Entry<Value>] {
        let count = try int32()
        guard count >= 0 else { throw SettingsFileError.truncated }
        var entries: [SettingsFile.Entry<Value>] = []
        for _ in 0..<count {
            let key = try string()
            entries.append(SettingsFile.Entry(key: key, value: try value(&self)))
        }
        return entries
    }
}

private struct ByteWriter {
    var bytes: [UInt8] = []

    mutating func append(_ raw: [UInt8]) { bytes += raw }
    mutating func append(_ byte: UInt8) { bytes.append(byte) }

    mutating func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes += $0 }
    }

    mutating func append(_ string: SettingsString) {
        var count = UInt32(string.utf8.count)
        while count >= 0x80 {
            bytes.append(UInt8(count & 0x7F) | 0x80)
            count >>= 7
        }
        bytes.append(UInt8(count))
        bytes += string.utf8
    }

    mutating func section<Value>(_ entries: [SettingsFile.Entry<Value>], value: (inout ByteWriter, Value) -> Void) {
        append(Int32(entries.count))
        for entry in entries {
            append(entry.key)
            value(&self, entry.value)
        }
    }
}
