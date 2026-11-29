import Compression
import Foundation

/// A zip file built in a test, shaped as .NET's `ZipArchive` writes one: deflated entries
/// with zeros in the local header and the sizes in a data descriptor and the central directory.
enum TestZip {
    enum Method { case stored, deflated }

    static func make(_ entries: [(name: String, contents: Data)], method: Method = .deflated) -> Data {
        var body = Data()
        var directory = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let stored = method == .deflated ? deflate(entry.contents) : entry.contents
            let crc = crc32(entry.contents)
            let offset = UInt32(body.count)
            let methodCode: UInt16 = method == .deflated ? 8 : 0

            body.append(le: UInt32(0x0403_4B50))
            body.append(le: UInt16(20))
            body.append(le: UInt16(0x0008)) // sizes in a data descriptor
            body.append(le: methodCode)
            body.append(le: UInt32(0)) // time and date
            body.append(le: UInt32(0)) // CRC, in the descriptor
            body.append(le: UInt32(0))
            body.append(le: UInt32(0))
            body.append(le: UInt16(name.count))
            body.append(le: UInt16(0))
            body.append(name)
            body.append(stored)
            body.append(le: UInt32(0x0807_4B50))
            body.append(le: crc)
            body.append(le: UInt32(stored.count))
            body.append(le: UInt32(entry.contents.count))

            directory.append(le: UInt32(0x0201_4B50))
            directory.append(le: UInt16(20))
            directory.append(le: UInt16(20))
            directory.append(le: UInt16(0x0008))
            directory.append(le: methodCode)
            directory.append(le: UInt32(0))
            directory.append(le: crc)
            directory.append(le: UInt32(stored.count))
            directory.append(le: UInt32(entry.contents.count))
            directory.append(le: UInt16(name.count))
            directory.append(le: UInt16(0))
            directory.append(le: UInt16(0))
            directory.append(le: UInt16(0))
            directory.append(le: UInt16(0))
            directory.append(le: UInt32(0))
            directory.append(le: offset)
            directory.append(name)
        }
        var end = Data()
        end.append(le: UInt32(0x0605_4B50))
        end.append(le: UInt32(0))
        end.append(le: UInt16(entries.count))
        end.append(le: UInt16(entries.count))
        end.append(le: UInt32(directory.count))
        end.append(le: UInt32(body.count))
        end.append(le: UInt16(0))
        return body + directory + end
    }

    private static func deflate(_ data: Data) -> Data {
        var output = Data(count: data.count + 1024)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    destination.baseAddress!.assumingMemoryBound(to: UInt8.self), destination.count,
                    source.baseAddress!.assumingMemoryBound(to: UInt8.self), data.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        return output.prefix(written)
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }
}

private extension Data {
    mutating func append<Value: FixedWidthInteger>(le value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
