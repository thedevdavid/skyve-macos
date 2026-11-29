import AppKit
import UniformTypeIdentifiers

/// Asks where to save an export, starting on the Desktop. The core saves the file there
/// through `WriteGate.export`, so the app never writes it itself. The panel is a sheet on the
/// key window, or a window of its own when there is none, and never blocks the main thread.
@MainActor
enum SavePanel {
    static func chooseFile(named name: String, type: UTType) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        let response = await withCheckedContinuation { (continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) in
            if let window = NSApp.keyWindow {
                panel.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            } else {
                panel.begin { continuation.resume(returning: $0) }
            }
        }
        return response == .OK ? panel.url : nil
    }
}
