import Foundation

/// What the app shows about Cupertino: its last **Cupertino report**, the installed
/// Cupertino's **Fix catalog**, where it is installed, and a one-line summary for the menu bar.
public struct Cupertino: Sendable, Equatable {
    public var report: CupertinoReportState
    /// The installed Cupertino's **Fix catalog**, or `nil` when Cupertino isn't installed or
    /// its DLL holds no catalog this app can read; the report then shows ids alone.
    public var fixCatalog: CupertinoFixCatalog?
    /// Cupertino's local mod folder, `Addons/Mods/Cupertino`, when it is there.
    public var installFolder: URL?
    /// The local mods folder, `Addons/Mods`, where Cupertino is installed.
    public var localModsFolder: URL

    /// Cupertino's folder in `Addons/Mods`.
    package static let modFolderName = "Cupertino"
    /// Cupertino's own folder in the **Game data folder**.
    package static let dataFolderName = "Cupertino"
    /// The report's file name in ``dataFolderName``.
    package static let reportFileName = "report.json"
    /// The report's path below the **Game data folder**.
    package static let reportPath = "\(dataFolderName)/\(reportFileName)"

    /// The report in one line, such as `Cupertino 0.9.7.14: 20 of 26 fixes applied, 4 warnings`.
    public var summary: String {
        switch report {
        case .notFound:
            return "Cupertino not installed or not run yet"
        case .unreadable:
            return "Cupertino's report can't be read"
        case .report(let report):
            var parts: [String] = []
            if report.isSafeMode { parts.append("safe mode") }
            parts.append("\(report.appliedFixes.count) of \(report.fixes.count) fixes applied")
            if !report.failedFixes.isEmpty { parts.append("\(report.failedFixes.count) failed") }
            parts.append(Self.count(report.warnings.count, "warning"))
            let name = report.version.map { "Cupertino \($0)" } ?? "Cupertino"
            return "\(name): \(parts.joined(separator: ", "))"
        }
    }

    private static func count(_ count: Int, _ noun: String) -> String {
        switch count {
        case 0: "no \(noun)s"
        case 1: "1 \(noun)"
        default: "\(count) \(noun)s"
        }
    }
}

/// Whether there is a **Cupertino report** and whether it could be read.
public enum CupertinoReportState: Sendable, Equatable {
    /// There is no report: Cupertino isn't installed, or the game hasn't run with it yet.
    case notFound
    /// A file is there but isn't a report this app can read, and why.
    case unreadable(String)
    case report(CupertinoReport)
}

extension Core {
    /// Cupertino's last report, its **Fix catalog** and install folder, read fresh.
    /// ``Change/cupertino`` says when to read them again.
    public func cupertino() async -> Cupertino {
        let localMods = roots.gameData.appending(path: GamePaths.localModsFolder, directoryHint: .isDirectory)
        let installFolder = existingFolder(localMods.appending(path: Cupertino.modFolderName, directoryHint: .isDirectory))
        return Cupertino(
            report: cupertinoReport(),
            fixCatalog: installFolder.flatMap(fixCatalog),
            installFolder: installFolder,
            localModsFolder: localMods
        )
    }

    private func fixCatalog(in installFolder: URL) -> CupertinoFixCatalog? {
        let dll = installFolder.appending(path: CupertinoFixCatalog.dllName)
        guard let bytes = AssemblyMetadata.embeddedResource(named: CupertinoFixCatalog.resourceName, contentsOf: dll)
        else { return nil }
        return CupertinoFixCatalog(parsing: bytes)
    }

    private func cupertinoReport() -> CupertinoReportState {
        let file = roots.gameData.appending(path: Cupertino.reportPath)
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return .notFound
        } catch {
            return .unreadable("It can't be opened: \(error.localizedDescription)")
        }
        do {
            return .report(try CupertinoReport(parsing: data))
        } catch {
            return .unreadable(error.reason)
        }
    }

    private func existingFolder(_ folder: URL) -> URL? {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory)
        return exists && isDirectory.boolValue ? folder : nil
    }
}
