import AppKit

/// Quits the app and opens it again, for settings that take effect at the start, such as the
/// folders. The new copy opens once this one has quit, so two copies never write at once.
/// Nothing in the app cancels a quit, so the wait always ends.
enum AppRelaunch {
    static func relaunch() {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$2""#, "sh",
            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path(percentEncoded: false),
        ]
        // If the helper can't start, the app still quits, and the player opens it again.
        try? process.run()
        NSApplication.shared.terminate(nil)
    }
}
