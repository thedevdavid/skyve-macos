import Darwin
import Foundation

/// Where removed files go. Nothing the app removes from the game's or Skyve's folders is
/// deleted for good: it is moved here.
///
/// The app passes ``SystemTrash``. Tests pass their own, which moves into a temporary folder,
/// so no test fills the user's Trash.
public protocol Trash: Sendable {
    /// Moves `item` to the Trash and returns where it now is.
    func moveToTrash(_ item: URL) throws -> URL
}

/// The user's Trash, through `FileManager.trashItem`.
public struct SystemTrash: Trash {
    public init() {}

    public func moveToTrash(_ item: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: item, resultingItemURL: &resulting)
        return (resulting as URL?) ?? item
    }
}

/// One file or folder moved to the Trash.
public struct TrashedItem: Sendable, Equatable {
    /// Where it was.
    public var original: URL
    /// Where it is now, in the Trash.
    public var inTrash: URL
}

/// One file or folder that was not moved to the Trash, and why.
public struct UntrashedItem: Sendable, Equatable {
    public var item: URL
    public var reason: String
}

/// One file or folder the ``WriteGate`` is asked to move to the Trash, and the folder it must
/// lie strictly inside.
struct PlannedTrash: Sendable, Equatable {
    var item: URL
    var allowedIn: URL
}

/// What ``WriteGate/moveToTrash(_:trash:probe:whileGameRuns:)`` did.
struct TrashMoves: Sendable, Equatable {
    var moved: [TrashedItem] = []
    var failed: [UntrashedItem] = []
}

extension WriteGate {
    /// Moves each of `items` to `trash`, one at a time, under the same rules as
    /// ``write(_:probe:whileGameRuns:)``: the policy must allow writes, and the process probe
    /// is asked afresh before the first move and again right before each one. A Skyve.exe, or
    /// with `whileGameRuns` false a game, that starts part way leaves the rest where they are,
    /// listed as failed with the reason.
    ///
    /// An item is moved only when it lies strictly inside its `allowedIn` folder, compared
    /// after following symbolic links in the folders above it; anything else, and the folder
    /// itself, is listed as failed and left where it is. An item that is already gone is
    /// skipped.
    func moveToTrash(
        _ items: [PlannedTrash],
        trash: some Trash,
        probe: any ProcessProbe,
        whileGameRuns: Bool
    ) async throws(WriteFailure) -> TrashMoves {
        try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        var moves = TrashMoves()
        for (index, planned) in items.enumerated() {
            let item = planned.item
            let allowed = Self.resolvedPath(planned.allowedIn)
            guard FileManager.default.fileExists(atPath: item.path(percentEncoded: false)) || Self.isSymbolicLink(item) else { continue }
            // The item itself isn't followed: a link is moved as a link.
            let path = Self.resolvedPath(item.deletingLastPathComponent()) + "/"
                + item.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
            guard path.hasPrefix(allowed + "/"), path.count > allowed.count + 1 else {
                moves.failed.append(UntrashedItem(item: item, reason: "it is outside the folders the app may change"))
                continue
            }
            do {
                try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
            } catch {
                // Skyve.exe or the game started: the rest stay where they are.
                moves.failed += items[index...].map { UntrashedItem(item: $0.item, reason: error.message) }
                break
            }
            do {
                moves.moved.append(TrashedItem(original: item, inTrash: try trash.moveToTrash(item)))
            } catch {
                moves.failed.append(UntrashedItem(item: item, reason: error.localizedDescription))
            }
        }
        return moves
    }

    /// Deletes one file of Skyve's that Skyve itself deletes, such as an emptied
    /// `SubscriptionTransfer.xml`, after the same checks as ``write(_:probe:whileGameRuns:)``.
    /// A file that is already gone is left so. Like a write, it acts on a symbolic link's
    /// target, so the link stays.
    func removeFile(_ file: URL, probe: any ProcessProbe, whileGameRuns: Bool) async throws(WriteFailure) {
        try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        let file = file.resolvingSymlinksInPath()
        let path = file.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return }
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            throw .failed(path: path, reason: error.localizedDescription)
        }
    }

    /// Removes a file or folder of the app's own storage folder, `storage`, such as a cleared
    /// record or a staging folder that was never moved into place. Allowed only below it,
    /// whatever the policy, like ``authorizeAppStorageWrite(to:in:)``. Something already gone
    /// is left so.
    func removeFromAppStorage(_ item: URL, in storage: URL?) throws {
        try authorizeAppStorageWrite(to: item, in: storage)
        guard FileManager.default.fileExists(atPath: item.path(percentEncoded: false)) else { return }
        try FileManager.default.removeItem(at: item)
    }

    // MARK: Moves

    /// Makes the folder, and any folder above it, when it doesn't exist, after the same checks
    /// as ``write(_:probe:whileGameRuns:)``.
    func createFolder(_ folder: URL, probe: any ProcessProbe, whileGameRuns: Bool) async throws(WriteFailure) {
        try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .failed(path: folder.path(percentEncoded: false), reason: error.localizedDescription)
        }
    }

    /// Renames `file` to `destination` in one step, keeping its bytes and modification date,
    /// and never over an existing file, after the same checks as
    /// ``write(_:probe:whileGameRuns:)``. With `alongside`, that file's new bytes are staged
    /// first and replace it right after the rename, with no look at the process table between
    /// the two; when it can't be replaced, the rename is undone. A playset rename moves the
    /// playset with `CurrentPlayset` rewritten alongside.
    func move(_ file: URL, to destination: URL, alongside planned: PlannedWrite? = nil, probe: any ProcessProbe, whileGameRuns: Bool) async throws(WriteFailure) {
        try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        var staged: (temporary: URL, file: URL)?
        if let planned, case .rewritten(let data) = planned.write {
            let target = planned.file.resolvingSymlinksInPath()
            let temporary = target.deletingLastPathComponent().appending(path: ".\(target.lastPathComponent).skyve-macos-\(UUID().uuidString)")
            do {
                try data.write(to: temporary, options: .withoutOverwriting)
            } catch {
                throw .failed(path: Self.filePath(target), reason: error.localizedDescription)
            }
            staged = (temporary, target)
        }
        func discardStaged() {
            if let staged { try? FileManager.default.removeItem(at: staged.temporary) }
        }

        do {
            try await authorizeWrite(probe: probe, whileGameRuns: whileGameRuns)
        } catch {
            discardStaged()
            throw error
        }
        guard renamex_np(Self.filePath(file), Self.filePath(destination), UInt32(RENAME_EXCL)) == 0 else {
            let reason = String(cString: strerror(errno))
            discardStaged()
            throw .failed(path: Self.filePath(destination), reason: reason)
        }
        if let staged, rename(Self.filePath(staged.temporary), Self.filePath(staged.file)) != 0 {
            let reason = String(cString: strerror(errno))
            _ = renamex_np(Self.filePath(destination), Self.filePath(file), UInt32(RENAME_EXCL))
            discardStaged()
            throw .failed(path: Self.filePath(staged.file), reason: reason)
        }
    }

    private static func filePath(_ url: URL) -> String {
        url.path(percentEncoded: false)
    }

    /// The path with symbolic links followed and no trailing slash, lowercased and composed
    /// as APFS compares names.
    private static func resolvedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }
}
