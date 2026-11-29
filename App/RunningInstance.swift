import AppKit
import SkyveCore

/// Keeps one copy of the app running, for the **Single writer** rule, and hands the
/// command-line options to it, as Skyve does over its named pipe. macOS doesn't pass
/// `open --args` to a running app, and running the executable or `open -n` starts a second
/// copy; that copy forwards its options, with none at all when it was started bare, and quits
/// instead. Only this user's own processes can post the notification. Like Skyve's pipe it is
/// sent once, with no answer.
enum RunningInstance {
    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "skyve-macos"
    private static let notification = Notification.Name("\(bundleIdentifier).arguments")
    private static let argumentsKey = "arguments"

    /// Posts the arguments to the copy of this app that started first and returns `true`, so
    /// this copy quits before opening anything; that copy brings its window forward unless
    /// the arguments keep it closed. Returns `false` when this copy is the first. Two copies
    /// started together agree on which is first, by start time and then process id, so one
    /// of them always stays. Debug runs on the fixtures, screenshot runs and log bundle runs
    /// never forward, so they can't reach a copy of the same build open on the live folders.
    static func forward(_ arguments: [String]) -> Bool {
        #if DEBUG
        if FixtureSetup.requestedFolder != nil || ScreenshotRun.requested != nil || LogBundleSaveRun.requested != nil { return false }
        #endif
        guard let running = firstCopy() else { return false }
        let forwarded = AppRequest.argumentsAskForRequests(arguments) ? arguments : []
        DistributedNotificationCenter.default().postNotificationName(
            notification, object: bundleIdentifier, userInfo: [argumentsKey: forwarded], deliverImmediately: true)
        if !AppRequest.argumentsKeepWindowClosed(arguments) {
            running.activate()
        }
        return true
    }

    /// Another copy of this app that started before this one.
    private static func firstCopy() -> NSRunningApplication? {
        let own = ProcessInfo.processInfo.processIdentifier
        let ownOrder = startOrder(of: own)
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first { other in
            guard other.processIdentifier != own, !other.isTerminated else { return false }
            return startOrder(of: other.processIdentifier) < ownOrder
        }
    }

    /// When a process started, from the kernel, then its id. `launchDate` can't be used: it is
    /// `nil` for a copy started from its executable rather than through Launch Services. A
    /// process whose start can't be read counts as the earliest, so this copy defers to it.
    private static func startOrder(of pid: pid_t) -> (seconds: UInt64, microseconds: UInt64, pid: pid_t) {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return (0, 0, pid) }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec, pid)
    }

    /// Calls `receive` with each set of arguments another copy forwards: empty when that copy
    /// was started with none, which asks for the window.
    static func receiveForwardedArguments(_ receive: @escaping @MainActor ([String]) -> Void) {
        let key = argumentsKey
        DistributedNotificationCenter.default().addObserver(
            forName: notification, object: bundleIdentifier, queue: .main) { note in
            guard let arguments = note.userInfo?[key] as? [String] else { return }
            MainActor.assumeIsolated { receive(arguments) }
        }
    }
}
