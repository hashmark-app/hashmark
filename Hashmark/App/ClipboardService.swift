import AppKit
import HashmarkCore

enum ClipboardService {
    private static let legacyString = NSPasteboard.PasteboardType("NSStringPboardType")

    private static func usable(_ text: String?) -> String? {
        guard let text, text.contains(where: { !$0.isWhitespace }) else { return nil }
        return text
    }

    private static func plainText(from selection: NSPasteboard) -> String? {
        usable(selection.string(forType: .string)) ?? usable(selection.string(forType: legacyString))
    }

    /// Services receive the selection on a request-specific pasteboard. Try each representation
    /// before reporting an empty selection, preserving plain text (including indentation) verbatim.
    static func markdown(from selection: NSPasteboard) -> String? {
        if let html = selection.string(forType: .html), let markdown = HTMLToMarkdown.convert(html) {
            return markdown
        }
        if let rtf = selection.data(forType: .rtf), rtf.count <= HTMLToMarkdown.maxInputBytes,
           let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            if let markdown = HTMLToMarkdown.convert(attributed: attributed) { return markdown }
            // The converter declines monospaced code. A rich-only sender still has its source.
            return plainText(from: selection) ?? usable(attributed.string)
        }
        return plainText(from: selection)
    }

    static func copyAsRichText(from selection: NSPasteboard, to clipboard: NSPasteboard) -> String? {
        guard let source = plainText(from: selection) else { return L10n.text("The selection has no text.") }
        let item = RichTextExport.pasteboardItem(from: RichTextExport.export(markdown: source))
        clipboard.clearContents()
        guard clipboard.writeObjects([item]) else { return L10n.text("Hashmark could not write to the clipboard.") }
        return nil
    }

    static func convertToMarkdown(from selection: NSPasteboard, to clipboard: NSPasteboard) -> String? {
        guard let text = markdown(from: selection) else { return L10n.text("The selection has no text.") }
        clipboard.clearContents()
        // No NSReturnTypes (see Info.plist): writing the request pasteboard would be a
        // replacement the service no longer offers. The clipboard result is the contract.
        guard clipboard.setString(text, forType: .string) else { return L10n.text("Hashmark could not write to the clipboard.") }
        return nil
    }
}

extension AppDelegate {
    @objc func copyAsRichText(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        error.pointee = ClipboardService.copyAsRichText(from: pboard, to: .general) as NSString?
    }

    @objc func convertToMarkdown(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        error.pointee = ClipboardService.convertToMarkdown(from: pboard, to: .general) as NSString?
    }
}
