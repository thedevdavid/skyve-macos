import Foundation

/// Reads the files in a zip, in memory: stored and deflated entries, as `zip`, Finder and .NET
/// write them. Nothing is extracted to disk.
///
/// Sizes and offsets come from the central directory. Every offset is checked against the
/// file, and every entry read is checked by its size and CRC-32, so a cut or damaged zip throws
/// instead of giving part of a file. Zip64, encrypted entries and other compression methods
/// aren't read.
struct ZipReader {
    struct Damaged: Error {}

    /// The largest entry read, uncompressed.
    static let entrySizeLimit = 1 << 30

    struct Entry {
        /// The path inside the zip, with `/` between folders, also where the writer used `\`.
        var name: String
        fileprivate var method: UInt16
        fileprivate var flags: UInt16
        fileprivate var crc: UInt32
        fileprivate var compressedSize: Int
        fileprivate var size: Int
        fileprivate var localHeader: Int
    }

    private let bytes: Data
    /// Every file in the zip, in the central directory's order. Folders aren't listed.
    let entries: [Entry]

    init(_ data: Data) throws(Damaged) {
        bytes = data
        let end = try Self.endOfCentralDirectory(in: bytes)
        let count = Int(try bytes.le16(end + 10))
        let directorySize = Int(try bytes.le32(end + 12))
        let directoryStart = Int(try bytes.le32(end + 16))
        guard count != 0xFFFF, directoryStart != 0xFFFF_FFFF, directoryStart + directorySize <= end else { throw Damaged() }

        var entries: [Entry] = []
        var offset = directoryStart
        for _ in 0..<count {
            guard try bytes.le32(offset) == 0x0201_4B50 else { throw Damaged() }
            let nameLength = Int(try bytes.le16(offset + 28))
            let extraLength = Int(try bytes.le16(offset + 30))
            let commentLength = Int(try bytes.le16(offset + 32))
            let name = try bytes.slice(offset + 46, nameLength)
            let entry = Entry(
                name: String(decoding: name, as: UTF8.self).replacing("\\", with: "/"),
                method: try bytes.le16(offset + 10),
                flags: try bytes.le16(offset + 8),
                crc: try bytes.le32(offset + 16),
                compressedSize: Int(try bytes.le32(offset + 20)),
                size: Int(try bytes.le32(offset + 24)),
                localHeader: Int(try bytes.le32(offset + 42))
            )
            if !entry.name.hasSuffix("/") { entries.append(entry) }
            offset += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    /// The entry's bytes, uncompressed and checked.
    func contents(of entry: Entry) throws(Damaged) -> Data {
        let isEncrypted = entry.flags & 1 != 0
        let isZip64 = entry.size == 0xFFFF_FFFF || entry.compressedSize == 0xFFFF_FFFF || entry.localHeader == 0xFFFF_FFFF
        guard !isEncrypted, !isZip64, entry.size <= Self.entrySizeLimit,
              try bytes.le32(entry.localHeader) == 0x0403_4B50
        else { throw Damaged() }
        let start = entry.localHeader + 30 + Int(try bytes.le16(entry.localHeader + 26)) + Int(try bytes.le16(entry.localHeader + 28))
        let stored = try bytes.slice(start, entry.compressedSize)

        let contents: Data
        switch entry.method {
        case 0:
            contents = stored
        case 8 where entry.size == 0:
            contents = Data()
        case 8:
            // Foundation's zlib is raw deflate, as zip stores it.
            guard let inflated = try? (stored as NSData).decompressed(using: .zlib) as Data else { throw Damaged() }
            contents = inflated
        default:
            throw Damaged()
        }
        guard contents.count == entry.size, CRC32.checksum(contents) == entry.crc else { throw Damaged() }
        return contents
    }

    /// Where the end of central directory record starts: the last one, within the 64 KB a zip
    /// comment can take before it.
    private static func endOfCentralDirectory(in bytes: Data) throws(Damaged) -> Int {
        guard bytes.count >= 22 else { throw Damaged() }
        var offset = bytes.count - 22
        let earliest = max(0, offset - 0xFFFF)
        while offset >= earliest {
            if try bytes.le32(offset) == 0x0605_4B50 { return offset }
            offset -= 1
        }
        throw Damaged()
    }
}

private extension Data {
    /// `count` bytes from `offset`, counted from the first byte.
    func slice(_ offset: Int, _ count: Int) throws(ZipReader.Damaged) -> Data {
        guard offset >= 0, count >= 0, offset <= self.count - count else { throw ZipReader.Damaged() }
        return subdata(in: startIndex + offset..<startIndex + offset + count)
    }

    func le16(_ offset: Int) throws(ZipReader.Damaged) -> UInt16 {
        guard offset >= 0, offset <= count - 2 else { throw ZipReader.Damaged() }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    func le32(_ offset: Int) throws(ZipReader.Damaged) -> UInt32 {
        guard offset >= 0, offset <= count - 4 else { throw ZipReader.Damaged() }
        return (0..<4).reduce(UInt32(0)) { value, index in value | UInt32(self[startIndex + offset + index]) << (8 * index) }
    }
}
