import Foundation

extension Core {
    /// The file extensions an import reads: a playset file, a Skyve log zip holding one, or a
    /// Load Order Mod playset.
    public static let importablePlaysetExtensions = ["json", "zip", "xml"]

    /// The name an import of `file` gives its playset, as Skyve names one: the file's name
    /// without its extension, for a log zip too.
    public static func importedPlaysetName(of file: URL) -> String {
        file.deletingPathExtension().lastPathComponent
    }

    /// Imports a playset file, or the `Skyve\LogProfile.json` playset inside one of Skyve's log
    /// zips, as a new playset named `name`, and returns that name. The file is copied with its
    /// bytes, never moved, and isn't made current. A Load Order Mod `.xml` playset is
    /// converted as ``convertLoadOrderModPlaysets(timeZone:)`` converts one, and left where it is, as
    /// Skyve's import leaves it.
    ///
    /// Where it differs from Skyve on purpose: Skyve moves the file into `Profiles/`, and opens
    /// the existing playset instead when one has the name; here the player's file stays where
    /// it is, and a taken name is refused so another can be picked. A log zip's playset is
    /// marked temporary, which Skyve's next start deletes; the import clears that mark, on any
    /// imported playset, so the playset is kept.
    @discardableResult
    public func importPlayset(from file: URL, as name: String? = nil) async throws(PlaysetEditFailure) -> String {
        try await refuseInReadOnlyMode()
        let name = name ?? Self.importedPlaysetName(of: file)
        let bytes = file.pathExtension.lowercased() == "xml"
            ? try loadOrderModPlaysetBytes(of: file, named: name)
            : try Self.importedPlaysetBytes(of: file)
        try await serially { () async throws(PlaysetEditFailure) in
            let destination = try newPlaysetFile(named: name)
            try await writeNewPlayset(bytes, to: destination)
        }
        return name
    }

    /// The playset bytes to import from `file`: a `.zip` holds them as Skyve's log entry.
    /// They must read as a playset; a temporary one has its mark cleared.
    private static func importedPlaysetBytes(of file: URL) throws(PlaysetEditFailure) -> Data {
        let contents: Data
        do {
            contents = try Data(contentsOf: file, options: .mappedIfSafe)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        var bytes = contents
        if file.pathExtension.lowercased() == "zip" {
            let entry: Data?
            do throws(ZipEntryReader.Failure) {
                entry = try ZipEntryReader(contents).contents(ofFirst: ["Skyve\\LogProfile.json", "Skyve/LogProfile.json"])
            } catch {
                throw .unreadable(error.description)
            }
            guard let entry else { throw .unreadable("the zip file has no Skyve/LogProfile.json") }
            bytes = entry
        }
        do {
            let json = try NewtonsoftJSON(parsing: bytes)
            guard try PlaysetFields(json).isTemporary else { return bytes }
            var document = PlaysetDocument(json: json)
            document.setBool("Temporary", to: false)
            return document.bytes
        } catch {
            throw .unreadable("\(error)")
        }
    }
}
