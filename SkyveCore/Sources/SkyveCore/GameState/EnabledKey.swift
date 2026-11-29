/// The `userGameState.cgs` key that holds a **Mod**'s **Enabled** flag.
///
/// The game builds it as `<folder name><hash>.enabled`, where the folder name has its last
/// extension removed (as .NET `Path.GetFileNameWithoutExtension` does) and the hash is the
/// Mono legacy 32-bit string hash of the exact mod path, in signed decimal.
package enum EnabledKey {
    /// The key for a mod path, which must be the exact string the game builds: an absolute
    /// macOS path with no trailing slash.
    package static func forMod(at path: String) -> String {
        "\(folderNameWithoutExtension(path))\(legacyHash(path)).enabled"
    }

    /// Mono 2.x `String.GetHashCode`: `h = h * 31 + c` over the UTF-16 code units, wrapping
    /// at 32 bits.
    package static func legacyHash(_ text: String) -> Int32 {
        text.utf16.reduce(Int32.zero) { $0 &* 31 &+ Int32($1) }
    }

    private static func folderNameWithoutExtension(_ path: String) -> Substring {
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last ?? Substring(path)
        guard let dot = name.lastIndex(of: ".") else { return name }
        return name[..<dot]
    }
}

/// How the game compares paths in `ModConfig.xml` and `AssetConfig.xml`: ignoring case and
/// treating `\` and `/` as equal. Doubled separators are not collapsed.
package enum GamePathComparison {
    package static func key(_ path: String) -> String {
        path.replacing("\\", with: "/").lowercased()
    }

    /// The order Skyve lists packages, mods and assets in: .NET's ordinal comparison ignoring
    /// case, which compares each UTF-16 unit after a simple uppercase mapping.
    package static func skyveOrder(_ first: String, _ second: String) -> Bool {
        upperUnits(first).lexicographicallyPrecedes(upperUnits(second))
    }

    /// `values` in ``skyveOrder(_:_:)`` of their paths, each path's key computed once.
    package static func sortedInSkyveOrder<Value>(_ values: [Value], by path: (Value) -> String) -> [Value] {
        values.map { (key: upperUnits(path($0)), value: $0) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }
            .map(\.value)
    }

    private static func upperUnits(_ text: String) -> [UInt16] {
        text.unicodeScalars.flatMap { scalar -> [UInt16] in
            let upper = scalar.properties.uppercaseMapping.unicodeScalars
            let simple = upper.count == 1 ? upper.first! : scalar
            return Array(String(simple).utf16)
        }
    }
}
