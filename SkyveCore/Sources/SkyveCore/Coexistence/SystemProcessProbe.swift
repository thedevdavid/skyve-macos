import AppKit
import Darwin

/// The process probe the app uses on a real Mac. It reads the process table.
///
/// - The game is a process running `Cities.app/Contents/MacOS/Cities`.
/// - Skyve.exe is a Wine process (its executable's name contains `wine`, such as CrossOver's
///   `wineloader`) with an argument containing `Skyve.exe`. That matches Wine's Skyve.exe and
///   its `winewrapper.exe`.
///
/// Updates come from system notifications, never from polling:
/// - NSWorkspace announces apps that start, which covers the game;
/// - a kqueue process source (`EVFILT_PROC`, `NOTE_EXIT`) on each matching process announces
///   its exit, which covers Skyve.exe.
///
/// Wine's Skyve.exe is not registered with Launch Services, so nothing announces it starting;
/// it is seen when another app starts, such as Wine's `explorer.exe`, or on a recheck.
/// ``Core/coexistenceUpdates()`` covers that by asking it to look again on each **Skyve folder**
/// change, and ``Core/coexistence()`` always reads the process table fresh.
public struct SystemProcessProbe: ProcessProbe {
    public init() {}

    public func runningProcesses() async -> RunningProcesses {
        ProcessTable.read().running
    }

    public func processUpdates(recheckingOn recheck: some AsyncSequence<Void, Never> & Sendable) -> AsyncStream<RunningProcesses> {
        let (stream, continuation) = AsyncStream.makeStream(of: RunningProcesses.self)
        let watcher = ProcessWatcher { continuation.yield($0) }
        let rechecking = Task {
            for await _ in recheck { watcher.refresh() }
        }
        continuation.onTermination = { _ in
            rechecking.cancel()
            watcher.stop()
        }
        return stream
    }
}

/// The game and Skyve.exe processes found in one read of the process table.
private struct ProcessTable: Equatable {
    var gameProcesses: Set<pid_t> = []
    var skyveProcesses: Set<pid_t> = []

    var running: RunningProcesses {
        RunningProcesses(isGameRunning: !gameProcesses.isEmpty, isSkyveRunning: !skyveProcesses.isEmpty)
    }

    var all: Set<pid_t> { gameProcesses.union(skyveProcesses) }

    static func read() -> ProcessTable {
        var table = ProcessTable()
        var arguments = ArgumentReader()
        for pid in allProcessIDs() where pid > 0 {
            guard let path = executablePath(of: pid) else { continue }
            if path.hasSuffix("/Cities.app/Contents/MacOS/Cities") {
                table.gameProcesses.insert(pid)
            } else if isWine(path), arguments.anyArgument(of: pid, contains: "skyve.exe") {
                table.skyveProcesses.insert(pid)
            }
        }
        return table
    }

    /// Whether the executable is one of Wine's, such as CrossOver's `wineloader` or
    /// `wine64-preloader`. Only those have their arguments read, which keeps a read cheap.
    private static func isWine(_ path: String) -> Bool {
        path.split(separator: "/").last?.range(of: "wine", options: .caseInsensitive) != nil
    }

    private static func allProcessIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        // Leave room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let found = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        return Array(pids.prefix(Int(max(found, 0))))
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Reads process arguments with `KERN_PROCARGS2`, reusing one buffer for a whole table read.
private struct ArgumentReader {
    private var buffer: [UInt8]

    init() {
        var maximum: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var argmax = [CTL_KERN, KERN_ARGMAX]
        let ok = sysctl(&argmax, 2, &maximum, &size, nil, 0) == 0 && maximum > 0
        buffer = [UInt8](repeating: 0, count: ok ? Int(maximum) : 0)
    }

    /// Whether any of the process's `argv` contains `needle`, ignoring ASCII case. False when
    /// the arguments can't be read, such as for another user's process.
    mutating func anyArgument(of pid: pid_t, contains needle: String) -> Bool {
        let needle = Array(needle.lowercased().utf8)
        var size = buffer.count
        var procargs = [CTL_KERN, KERN_PROCARGS2, pid]
        guard size > 0, sysctl(&procargs, 3, &buffer, &size, nil, 0) == 0 else { return false }
        return buffer.withUnsafeBufferPointer { bytes in
            let header = MemoryLayout<Int32>.size
            guard size > header else { return false }
            // Layout: argc, the executable path, padding NULs, then argc NUL-terminated
            // arguments, then the environment, which is never searched.
            var remaining = Int(UnsafeRawBufferPointer(bytes).loadUnaligned(as: Int32.self))
            var index = header
            func skipField() { while index < size, bytes[index] != 0 { index += 1 } }
            func skipNULs() { while index < size, bytes[index] == 0 { index += 1 } }
            skipField()
            skipNULs()
            while remaining > 0, index < size {
                let start = index
                skipField()
                if Self.contains(bytes[start..<index], needle) { return true }
                remaining -= 1
                index += 1
            }
            return false
        }
    }

    private static func contains(_ field: Slice<UnsafeBufferPointer<UInt8>>, _ needle: [UInt8]) -> Bool {
        guard field.count >= needle.count else { return false }
        var start = field.startIndex
        while start + needle.count <= field.endIndex {
            var matched = true
            for offset in 0..<needle.count {
                var byte = field[start + offset]
                if byte >= 65, byte <= 90 { byte += 32 }
                if byte != needle[offset] { matched = false; break }
            }
            if matched { return true }
            start += 1
        }
        return false
    }
}

/// Watches for the game or Skyve.exe starting or quitting. It reports what is running once at
/// the start, then each change.
private final class ProcessWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "skyve-macos.process-watcher")
    private let report: @Sendable (RunningProcesses) -> Void
    // Touched only on `queue` after `init`.
    private var table = ProcessTable()
    private var exitSources: [pid_t: any DispatchSourceProcess] = [:]
    private var observers: [any NSObjectProtocol] = []
    private var stopped = false

    init(report: @escaping @Sendable (RunningProcesses) -> Void) {
        self.report = report
        let center = NSWorkspace.shared.notificationCenter
        // Quits are covered by the exit sources. Set before any work reaches `queue`.
        observers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: nil) {
                [weak self] _ in self?.refresh()
            },
        ]
        queue.async { [self] in
            table = ProcessTable.read()
            armExitSources()
            report(table.running)
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
            observers = []
            exitSources.values.forEach { $0.cancel() }
            exitSources = [:]
        }
    }

    /// Reads the process table again and reports the processes if they changed.
    func refresh() {
        queue.async { [self] in
            guard !stopped else { return }
            let previous = table.running
            table = ProcessTable.read()
            armExitSources()
            if table.running != previous { report(table.running) }
        }
    }

    /// Watches every matching process for its exit. A process that exits before its source
    /// is armed is caught by reading the table once more afterwards.
    private func armExitSources() {
        var armedNew = false
        for pid in table.all where exitSources[pid] == nil {
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
            source.setEventHandler { [weak self] in self?.processExited(pid) }
            source.resume()
            exitSources[pid] = source
            armedNew = true
        }
        for (pid, source) in exitSources where !table.all.contains(pid) {
            source.cancel()
            exitSources[pid] = nil
        }
        if armedNew {
            let afterArming = ProcessTable.read()
            if afterArming != table {
                table = afterArming
                armExitSources()
            }
        }
    }

    private func processExited(_ pid: pid_t) {
        exitSources[pid]?.cancel()
        exitSources[pid] = nil
        refresh()
    }
}
