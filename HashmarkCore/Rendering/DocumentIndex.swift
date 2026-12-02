import Foundation

/// Title, outline, word count and HTML for one document. Shared by the status bar, the CLI,
/// Shortcuts and Spotlight so none of them reimplements the renderer or the word count.
public enum DocumentIndex {
    /// Plain text indexed for Spotlight. Longer documents are truncated here.
    public static let spotlightByteLimit = 100_000

    /// The first heading, or the file name without its extension when the document has none.
    public static func title(of markdown: String, fileName: String) -> String {
        if let heading = MarkdownRenderer.render(markdown).headings.first(where: { !$0.title.isEmpty }) {
            return heading.title
        }
        return (fileName as NSString).deletingPathExtension
    }

    /// The document's headings, in order.
    public static func outline(_ markdown: String) -> [OutlineHeading] {
        MarkdownRenderer.render(markdown).headings
    }

    /// Words, characters and reading time, the same count as the status bar.
    public static func statistics(_ markdown: String) -> (words: Int, characters: Int, readingMinutes: Int) {
        TextStatistics.compute(markdown)
    }

    /// A sanitized HTML fragment.
    public static func htmlFragment(_ markdown: String) -> String {
        MarkdownRenderer.render(markdown).html
    }

    /// Plain text for Spotlight: the source, cut at a character boundary under the byte cap.
    public static func spotlightContent(_ markdown: String) -> String {
        let bytes = Data(markdown.utf8)
        guard bytes.count > spotlightByteLimit else { return markdown }
        var end = spotlightByteLimit
        while end > 0, (bytes[end] & 0xC0) == 0x80 { end -= 1 }
        return String(decoding: bytes.prefix(end), as: UTF8.self)
    }
}
