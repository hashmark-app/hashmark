import AppKit

/// Keeps the next document window built ahead of time (window, toolbar, editor, splits, status
/// bar: ~35 ms, plus its first layout), made while the app is idle after a window opens, so
/// opening another document only has to put its text in and show it. Like `PreviewPool`.
/// A spare built for other settings (font size, view mode, sidebar) is discarded, not reused.
enum WindowPool {
    private static var spare: DocumentWindowController?
    private static var spareSettings: Settings?
    private static var refillScheduled = false

    private struct Settings: Equatable {
        let fontSize: CGFloat
        let viewMode: ViewMode
        let showSidebar: Bool
        static var current: Settings {
            Settings(fontSize: AppSettings.fontSize, viewMode: ViewMode.stored, showSidebar: AppSettings.showSidebar)
        }
    }

    /// A window controller for a document being opened.
    static func take() -> DocumentWindowController {
        defer { spare = nil; spareSettings = nil }
        if let spare, spareSettings == .current {
            OpenTrace.mark("spare window taken")
            return spare
        }
        return DocumentWindowController()
    }

    /// Builds the spare once the app is idle (after the window that just opened has settled).
    /// HASHMARK_NO_SPARE_WINDOW=1 turns the pool off (to measure what opening a window really costs).
    static let isEnabled = ProcessInfo.processInfo.environment["HASHMARK_NO_SPARE_WINDOW"] != "1"

    static func prewarmSoon() {
        guard isEnabled, !refillScheduled, spare == nil else { return }
        refillScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            refillScheduled = false
            guard spare == nil else { return }
            let controller = DocumentWindowController()
            spare = controller
            spareSettings = .current
            // Its first layout on a later turn, so neither step holds the main thread long.
            DispatchQueue.main.async { [weak controller] in controller?.window?.layoutIfNeeded() }
        }
    }
}
