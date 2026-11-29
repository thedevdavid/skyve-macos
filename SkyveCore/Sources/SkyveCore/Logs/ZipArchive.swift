import Foundation

/// A zip file of stored (uncompressed) entries with UTF-8 names, built in memory.
///
/// Stored entries keep the writer small and need no compression library. Every entry and the
/// whole archive must stay under 4 GB, since there is no Zip64.
struct ZipArchive {
    private var body = Data()
    private var centralDirectory = Data()
    private(set) var entryNames: [String] = []
    private let time: UInt16
    private let date: UInt16

    /// Every entry is dated `modified`, in the Mac's time zone, as zip's MS-DOS dates are local.
    init(modified: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: modified)
        time = UInt16((parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2)
        date = UInt16(max((parts.year ?? 1980) - 1980, 0) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1))
    }

    mutating func add(_ name: String, _ contents: Data) {
        let nameBytes = Data(name.utf8)
        let crc = CRC32.checksum(contents)
        let offset = UInt32(body.count)

        var local = Data()
        local.append(le: UInt32(0x0403_4B50))
        local.append(le: UInt16(20)) // version needed
        local.append(le: UInt16(0x0800)) // UTF-8 names
        local.append(le: UInt16(0)) // stored
        local.append(le: time)
        local.append(le: date)
        local.append(le: crc)
        local.append(le: UInt32(contents.count))
        local.append(le: UInt32(contents.count))
        local.append(le: UInt16(nameBytes.count))
        local.append(le: UInt16(0)) // extra field
        body.append(local)
        body.append(nameBytes)
        body.append(contents)

        var central = Data()
        central.append(le: UInt32(0x0201_4B50))
        central.append(le: UInt16(0x0314)) // made by Unix, version 2.0
        central.append(le: UInt16(20))
        central.append(le: UInt16(0x0800))
        central.append(le: UInt16(0))
        central.append(le: time)
        central.append(le: date)
        central.append(le: crc)
        central.append(le: UInt32(contents.count))
        central.append(le: UInt32(contents.count))
        central.append(le: UInt16(nameBytes.count))
        central.append(le: UInt16(0)) // extra field
        central.append(le: UInt16(0)) // comment
        central.append(le: UInt16(0)) // disk
        central.append(le: UInt16(0)) // internal attributes
        central.append(le: UInt32(0o100644) << 16) // a regular file, rw-r--r--
        central.append(le: offset)
        central.append(nameBytes)
        centralDirectory.append(central)
        entryNames.append(name)
    }

    var data: Data {
        var end = Data()
        end.append(le: UInt32(0x0605_4B50))
        end.append(le: UInt16(0))
        end.append(le: UInt16(0))
        end.append(le: UInt16(entryNames.count))
        end.append(le: UInt16(entryNames.count))
        end.append(le: UInt32(centralDirectory.count))
        end.append(le: UInt32(body.count))
        end.append(le: UInt16(0))
        return body + centralDirectory + end
    }
}

/// The CRC-32 zip uses (IEEE 802.3, reflected).
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { byte in
        (0..<8).reduce(UInt32(byte)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }

    static func checksum(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { crc, byte in table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    }
}

private extension Data {
    mutating func append<Value: FixedWidthInteger>(le value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
