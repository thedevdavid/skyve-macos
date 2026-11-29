import Foundation

/// What ``Core/convertLoadOrderModPlaysets(timeZone:)`` did.
public struct LoadOrderModConversion: Sendable, Equatable {
    /// The new playsets, by name. Each one's Load Order Mod file was moved into `Legacy/`.
    public var converted: [String]
    /// The files left where they are, by name, with the reason: a playset already has the
    /// name, `Legacy/` already has a file of that name, or the file can't be read.
    public var skipped: [String: String]
    /// Why the conversion stopped part way, such as Skyve.exe starting, leaving the files not
    /// yet converted where they are; `nil` when it went through every file.
    public var stopped: String?
}

extension Core {
    /// The Load Order Mod playsets in `LoadOrder/LOMPlaysets/` that a conversion would take,
    /// by name: every `.xml` file whose name can be a new playset's and isn't in `Legacy/` yet.
    public func loadOrderModPlaysetsToConvert() async -> [String] {
        loadOrderModFiles().compactMap { file in
            if case .success = plannedConversion(of: file) { PlaysetsReader.playsetName(of: file) } else { nil }
        }
    }

    /// Converts every Load Order Mod playset in `LoadOrder/LOMPlaysets/` into a new playset, as
    /// Skyve does when it starts: the playset is named after the file, and the file is moved
    /// into `LOMPlaysets/Legacy/` together with the new playset's write, so neither happens
    /// without the other. A file whose name a playset already has is left alone, as Skyve
    /// leaves it. Each playset is last used when its file was last written, in `timeZone`.
    public func convertLoadOrderModPlaysets(timeZone: TimeZone = .current) async throws(PlaysetEditFailure) -> LoadOrderModConversion {
        try await refuseInReadOnlyMode()
        return try await serially { () async throws(PlaysetEditFailure) -> LoadOrderModConversion in
            var outcome = LoadOrderModConversion(converted: [], skipped: [:], stopped: nil)
            let legacy = loadOrderModFolder.appending(path: "Legacy", directoryHint: .isDirectory)
            for file in loadOrderModFiles() {
                let name = PlaysetsReader.playsetName(of: file)
                let planned: (destination: URL, moved: URL)
                switch plannedConversion(of: file) {
                case .success(let plan): planned = plan
                case .failure(let reason):
                    outcome.skipped[name] = reason.message
                    continue
                }
                let bytes: Data
                do throws(PlaysetEditFailure) {
                    bytes = try loadOrderModPlaysetBytes(of: file, named: name, timeZone: timeZone)
                } catch {
                    outcome.skipped[name] = error.message
                    continue
                }
                do throws(PlaysetEditFailure) {
                    try await createPlaysetFolderIfNeeded()
                    if !FileManager.default.fileExists(atPath: legacy.path(percentEncoded: false)) {
                        try await gated { () async throws(WriteFailure) in try await writeGate.createFolder(legacy, probe: processProbe, whileGameRuns: true) }
                    }
                    try await gated { () async throws(WriteFailure) in
                        try await writeGate.move(file, to: planned.moved, alongside: PlannedWrite(file: planned.destination, write: .rewritten(bytes)), probe: processProbe, whileGameRuns: true)
                    }
                } catch {
                    outcome.stopped = error.message
                    break
                }
                outcome.converted.append(name)
            }
            return outcome
        }
    }

    /// The bytes of the playset Skyve makes of a Load Order Mod file, named `name`, last used
    /// when the file was last written, in `timeZone`.
    func loadOrderModPlaysetBytes(of file: URL, named name: String, timeZone: TimeZone = .current) throws(PlaysetEditFailure) -> Data {
        let contents: Data
        let modified: Date
        do {
            contents = try Data(contentsOf: file)
            modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .now
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        let legacy: LoadOrderModPlayset
        do throws(LoadOrderModPlayset.ReadError) {
            legacy = try LoadOrderModPlayset(contents)
        } catch {
            throw .unreadable(error.description)
        }
        let local = PathTokens(roots: roots)
        return legacy.playset(
            named: name,
            lastUsed: PlaysetDocument.dotNetLocalTime(modified, in: timeZone),
            tokens: PathTokens(roots.seenByGame),
            skipFileExists: { FileManager.default.fileExists(atPath: local.localPath($0)) }
        ).bytes
    }

    /// Where a conversion of `file` writes its playset and moves the file, or why it can't, as
    /// the player reads it: the name can't be a new playset's, or `Legacy/` already has a file
    /// of that name.
    private func plannedConversion(of file: URL) -> Result<(destination: URL, moved: URL), SkipReason> {
        let moved = loadOrderModFolder.appending(path: "Legacy/\(file.lastPathComponent)")
        do throws(PlaysetEditFailure) {
            let destination = try newPlaysetFile(named: PlaysetsReader.playsetName(of: file))
            if FileManager.default.fileExists(atPath: moved.path(percentEncoded: false)) {
                return .failure(SkipReason(message: "LOMPlaysets/Legacy already has a file named \(file.lastPathComponent)"))
            }
            return .success((destination, moved))
        } catch {
            return .failure(SkipReason(message: error.message))
        }
    }

    private struct SkipReason: Error {
        var message: String
    }

    private var loadOrderModFolder: URL {
        roots.gameData.appending(path: "LoadOrder/LOMPlaysets", directoryHint: .isDirectory)
    }

    private func loadOrderModFiles() -> [URL] {
        let contents = (try? FileManager.default.contentsOfDirectory(at: loadOrderModFolder, includingPropertiesForKeys: nil)) ?? []
        return contents
            .filter { $0.pathExtension.lowercased() == "xml" && !$0.lastPathComponent.hasPrefix(".") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
