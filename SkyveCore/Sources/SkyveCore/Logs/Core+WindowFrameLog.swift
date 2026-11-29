#if DEBUG
import CoreGraphics
import Foundation

extension Core {
    /// Records the main window's size and position in the app's own log, such as
    /// `Window: 1530×961 at (135, 124)`. Debug builds only, to follow how the window opens and
    /// is resized.
    public func recordWindowFrame(_ frame: CGRect, now: Date = .now) {
        appLog.record("Window: \(Int(frame.width))×\(Int(frame.height)) at (\(Int(frame.minX)), \(Int(frame.minY)))", at: now)
    }
}
#endif
