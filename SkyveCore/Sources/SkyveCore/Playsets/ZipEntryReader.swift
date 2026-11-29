import Compression
import Foundation

/// Reads one entry of a zip file, such as `Skyve\LogProfile.json` in Skyve's log zip.
///
/// Sizes, method and offset come from the central directory, since .NET writes zeros in the
/// local header and puts them in a data descriptor. Stored and deflated entries are read; a
/// Zip64 or encrypted zip is refused. Every offset is checked against the data, and an entry over 64 MB is
/// refused.
struct ZipEntryReader {
    enum Failure: Error, Equatable, CustomStringConvertible {
        case notAZip
        case damaged
        case unsupported(method: UInt16)
        case encrypted
        case zip64
        case tooLarge

        var description: String {
            switch self {
            case .notAZip: "it isn't a zip file"
            case .damaged: "the zip file is damaged"
            case .unsupported(let method): "the zip file uses compression method \(method), which isn't read"
            case .encrypted: "the zip entry is encrypted"
            case .zip64: "the zip file uses Zip64, which isn't read"
            case .tooLarge: "the zip entry is too large"
            }
        }
    }

    private struct Entry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var compressedSize: Int
        var size: Int
        var localHeader: Int
    }

    private static let largestEntry = 64 << 20

    private let data: Data
    private let entries: [Entry]

    init(_ data: Data) throws(Failure) {
        // A copy indexed from zero, so offsets in the file are offsets in the data.
        let bytes = Data(data)
        self.data = bytes
        // The end-of-central-directory record is the last 22 bytes, before a comment of up to 64 KB.
        guard bytes.count >= 22 else { throw .notAZip }
        let earliest = max(0, bytes.count - 22 - 0xFFFF)
        guard let end = stride(from: bytes.count - 22, through: earliest, by: -1).first(where: { bytes.uint32(at: $0) == 0x0605_4B50 }) else {
            throw .notAZip
        }
        guard let count = bytes.uint16(at: end + 10), let directoryOffset = bytes.uint32(at: end + 16) else { throw .damaged }
        // Zip64 marks the real values as stored elsewhere by setting these to all ones.
        if count == 0xFFFF || directoryOffset == 0xFFFF_FFFF { throw .zip64 }

        var entries: [Entry] = []
        var position = Int(directoryOffset)
        for _ in 0..<count {
            guard bytes.uint32(at: position) == 0x0201_4B50,
                  let flags = bytes.uint16(at: position + 8),
                  let method = bytes.uint16(at: position + 10),
                  let compressedSize = bytes.uint32(at: position + 20),
                  let size = bytes.uint32(at: position + 24),
                  let nameLength = bytes.uint16(at: position + 28),
                  let extraLength = bytes.uint16(at: position + 30),
                  let commentLength = bytes.uint16(at: position + 32),
                  let localHeader = bytes.uint32(at: position + 42),
                  let name = bytes.slice(at: position + 46, count: Int(nameLength))
            else { throw .damaged }
            if compressedSize == 0xFFFF_FFFF || size == 0xFFFF_FFFF || localHeader == 0xFFFF_FFFF { throw .zip64 }
            // Bit 11 marks UTF-8 names; .NET writes ASCII names without it, which read the same.
            entries.append(Entry(
                name: String(decoding: name, as: UTF8.self),
                method: method,
                flags: flags,
                compressedSize: Int(compressedSize),
                size: Int(size),
                localHeader: Int(localHeader)
            ))
            position += 46 + Int(nameLength) + Int(extraLength) + Int(commentLength)
        }
        self.entries = entries
    }

    /// The contents of the first entry with one of these names, or `nil` when there is none.
    func contents(ofFirst names: [String]) throws(Failure) -> Data? {
        guard let entry = names.lazy.compactMap({ name in entries.first { $0.name == name } }).first else { return nil }
        guard entry.flags & 0x1 == 0 else { throw .encrypted }
        guard entry.size <= Self.largestEntry, entry.compressedSize <= Self.largestEntry else { throw .tooLarge }
        guard data.uint32(at: entry.localHeader) == 0x0403_4B50,
              let nameLength = data.uint16(at: entry.localHeader + 26),
              let extraLength = data.uint16(at: entry.localHeader + 28),
              let stored = data.slice(at: entry.localHeader + 30 + Int(nameLength) + Int(extraLength), count: entry.compressedSize)
        else { throw .damaged }

        switch entry.method {
        case 0:
            guard stored.count == entry.size else { throw .damaged }
            return Data(stored)
        case 8:
            return try Self.inflate(stored, size: entry.size)
        default:
            throw .unsupported(method: entry.method)
        }
    }

    /// Raw deflate, which Compression's zlib algorithm decodes, to exactly `size` bytes.
    private static func inflate(_ compressed: Data, size: Int) throws(Failure) -> Data {
        if size == 0 { return Data() }
        guard !compressed.isEmpty else { throw .damaged }
        // One spare byte shows a stream longer than the directory says.
        var output = Data(count: size + 1)
        let written = output.withUnsafeMutableBytes { destination in
            compressed.withUnsafeBytes { source in
                compression_decode_buffer(
                    destination.baseAddress!.assumingMemoryBound(to: UInt8.self), size + 1,
                    source.baseAddress!.assumingMemoryBound(to: UInt8.self), compressed.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard written == size else { throw .damaged }
        return output.prefix(size)
    }
}

private extension Data {
    func slice(at offset: Int, count: Int) -> Data? {
        guard offset >= 0, count >= 0, offset <= self.count - count else { return nil }
        return self[(startIndex + offset)..<(startIndex + offset + count)]
    }

    func uint16(at offset: Int) -> UInt16? {
        littleEndian(at: offset, as: UInt16.self)
    }

    func uint32(at offset: Int) -> UInt32? {
        littleEndian(at: offset, as: UInt32.self)
    }

    private func littleEndian<Value: FixedWidthInteger>(at offset: Int, as _: Value.Type) -> Value? {
        slice(at: offset, count: MemoryLayout<Value>.size)?.reversed().reduce(Value.zero) { $0 << 8 | Value($1) }
    }
}
