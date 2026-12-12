import AppKit

/// Services menu: New Markdown Note from Selection. The selected text becomes a new untitled
/// document. Registered in Info.plist (`NSServices`); the method is the service's `NSMessage`.
enum SelectionService {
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
    @objc func newMarkdownNoteFromSelection(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = ClipboardService.markdown(from: pboard) else {
            error.pointee = L10n.text("The selection has no text.") as NSString
            return
        }
        if !SelectionService.openNote(with: text) {
            error.pointee = L10n.text("Hashmark could not open a new note.") as NSString
        }
    }
}
