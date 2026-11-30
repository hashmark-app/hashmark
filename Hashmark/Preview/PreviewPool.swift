import AppKit
import HashmarkCore

/// Keeps one preview web view loaded ahead of time, so opening a document never
/// waits for WebKit to start a web content process.
enum PreviewPool {
    private static var spare: PreviewController?
    private static var refillScheduled = false
    /// The spare is loaded in the folder of the last document opened: the next
    /// document is likely from the same folder, so its page needn't reload.
    private static var lastDirectory: URL?

    static var hasSpare: Bool { spare != nil }

    /// Creates the spare preview (call at launch, and it refills itself after use).
    static func prewarm() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard spare == nil else { return }
        let preview = PreviewController(allowRemoteImages: AppSettings.allowRemoteImages,
                                        themeCSS: PreviewThemes.theme(id: AppSettings.previewThemeID).css)
        preview.documentDirectory = lastDirectory
        spare = preview
    }

    /// A ready (or loading) preview for a new window.
    static func take(directory: URL? = nil) -> PreviewController {
        if let directory { lastDirectory = directory }
        let remote = AppSettings.allowRemoteImages
        let css = PreviewThemes.theme(id: AppSettings.previewThemeID).css
        defer { scheduleRefill() }
        if let preview = spare {
            spare = nil
            preview.allowRemoteImages = remote
            preview.themeCSS = css
            return preview
        }
        return PreviewController(allowRemoteImages: remote, themeCSS: css)
    }

    /// Creates the spare once the app is idle (after the window that's opening has appeared).
    static func prewarmSoon() { scheduleRefill() }

    private static func scheduleRefill() {
        guard !refillScheduled else { return }
        refillScheduled = true
        // After the window that just opened has finished its own work.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            refillScheduled = false
            prewarm()
        }
    }
}
