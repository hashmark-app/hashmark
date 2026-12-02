import AppKit

/// Services menu: New Markdown Note from Selection. The selected text becomes a new untitled
/// document. Registered in Info.plist (`NSServices`); the method is the service's `NSMessage`.
enum SelectionService {
    static let message = "newMarkdownNoteFromSelection:userData:error:"
    static let menuTitle = "New Markdown Note from Selection"

    /// The pasteboard types the service accepts. Public text covers a selection in another app.
    static let sendTypes = ["NSStringPboardType", "public.utf8-plain-text"]

    /// Opens an untitled document holding `text`. Returns false when the document cannot be created.
    @discardableResult
    static func openNote(with text: String) -> Bool {
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            (document as? MarkdownDocument)?.setInitialText(text)
            // The note exists only in this window: closing it asks to save, and autosave keeps it.
            document.updateChangeCount(.changeDone)
            NSApp.activate(ignoringOtherApps: true)
            return true
        } catch {
            NSApp.presentError(error)
            return false
        }
    }
}

extension AppDelegate {
    /// Called by the Services menu. `pboard` holds the selection; `error` is set when it has no text.
    @objc func newMarkdownNoteFromSelection(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pboard.string(forType: .string) else {
            error.pointee = L10n.text("The selection has no text.") as NSString
            return
        }
        if !SelectionService.openNote(with: text) {
            error.pointee = L10n.text("Hashmark could not open a new note.") as NSString
        }
    }
}
