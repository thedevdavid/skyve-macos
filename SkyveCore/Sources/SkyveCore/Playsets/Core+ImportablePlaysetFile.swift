import Foundation

extension Core {
    /// Whether an import can read `file`: a playset file, a Skyve log zip or a Load Order Mod
    /// playset, by its extension in any case.
    public static func isImportablePlaysetFile(_ file: URL) -> Bool {
        importablePlaysetExtensions.contains(file.pathExtension.lowercased())
    }
}
