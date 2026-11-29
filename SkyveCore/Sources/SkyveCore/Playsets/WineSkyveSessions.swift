import Foundation

/// Wine Skyve's saved current playset, from `SessionSettings.json` in each CrossOver bottle
/// at `<bottle>/drive_c/users/<user>/AppData/Local/Skyve-CS1/`. Only read. A missing bottles
/// folder, bottle or file is normal.
package struct WineSkyveSessions {
    enum Session: Equatable {
        /// The `CurrentProfile` saved in one bottle, `nil` when none is saved.
        case saved(bottle: String, playset: String?)
        case unreadable(file: URL, message: String)
    }

    var bottles: URL?

    /// One bottle user's `SessionSettings.json`, found by ``settingsFiles(in:)``.
    package struct SettingsFile: Sendable {
        package var bottle: String
        package var user: String
        package var file: URL
        /// The file's path below the bottles folder.
        package var relativePath: String { "\(bottle)/drive_c/users/\(user)/\(Self.pathInUserFolder)" } // swiftlint:disable:this unused_declaration - read by the fixture tool, outside the app build

        static let pathInUserFolder = "AppData/Local/Skyve-CS1/SessionSettings.json"
    }

    /// Every bottle user's `SessionSettings.json` that exists, sorted by bottle and user.
    /// The fixture tool copies the same files.
    package static func settingsFiles(in bottles: URL) -> [SettingsFile] {
        folders(in: bottles).flatMap { bottle in
            folders(in: bottle.appending(path: "drive_c/users", directoryHint: .isDirectory)).compactMap { user in
                let file = user.appending(path: SettingsFile.pathInUserFolder)
                guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
                return SettingsFile(bottle: bottle.lastPathComponent, user: user.lastPathComponent, file: file)
            }
        }
    }

    func read() -> [Session] {
        guard let bottles else { return [] }
        return Self.settingsFiles(in: bottles).compactMap { settings in
            guard let data = FileManager.default.contents(atPath: settings.file.path(percentEncoded: false)) else { return nil }
            return Self.session(in: data, file: settings.file, bottle: settings.bottle)
        }
    }

    private static func session(in data: Data, file: URL, bottle: String) -> Session {
        do {
            let document = try NewtonsoftJSON(parsing: data)
            guard case .object = document else {
                return .unreadable(file: file, message: "Wine Skyve's settings aren't a JSON object")
            }
            switch document["CurrentProfile"] {
            case nil, .null?: return .saved(bottle: bottle, playset: nil)
            case .string(let lexeme)?: return .saved(bottle: bottle, playset: lexeme.decoded)
            default: return .unreadable(file: file, message: "Wine Skyve's CurrentProfile isn't a name")
            }
        } catch {
            return .unreadable(file: file, message: "Couldn't read Wine Skyve's settings: \(error)")
        }
    }

    private static func folders(in folder: URL) -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return contents
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
