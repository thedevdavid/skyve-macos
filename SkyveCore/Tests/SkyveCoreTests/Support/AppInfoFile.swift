import Foundation

/// Writes a small Steam `appcache/appinfo.vdf` in the version 29 layout, for tests that need
/// Steam's own DLC names: a header with the string table's offset, one entry per app holding
/// `appinfo` → `common` → `name` and `type`, then the string table.
enum AppInfoFile {
    static func data(names: [UInt32: String]) -> Data {
        let strings = ["appinfo", "appid", "common", "name", "type"]
        func key(_ name: String) -> Data { le(UInt32(strings.firstIndex(of: name)!)) }
        func string(_ name: String, _ value: String) -> Data { Data([1]) + key(name) + Data(value.utf8) + Data([0]) }

        var apps = Data()
        for (id, name) in names.sorted(by: { $0.key < $1.key }) {
            var keyValues = Data([0]) + key("appinfo")
            keyValues += Data([2]) + key("appid") + le(id)
            keyValues += Data([0]) + key("common") + string("name", name) + string("type", "DLC") + Data([8])
            keyValues += Data([8, 8])
            // infoState, lastUpdated, picsToken, SHA-1, changeNumber, binary SHA-1
            var header = le(UInt32(2)) + le(UInt32(1_795_000_000))
            header += le(UInt64(0)) + Data(count: 20)
            header += le(UInt32(1)) + Data(count: 20)
            apps += le(id) + le(UInt32(header.count + keyValues.count)) + header + keyValues
        }
        apps += le(UInt32(0))

        let headerSize = 16
        var table = le(UInt32(strings.count))
        for name in strings { table += Data(name.utf8) + Data([0]) }
        return le(UInt32(0x0756_4429)) + le(UInt32(1)) + le(UInt64(headerSize + apps.count)) + apps + table
    }

    private static func le<Value: FixedWidthInteger>(_ value: Value) -> Data {
        withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
}
