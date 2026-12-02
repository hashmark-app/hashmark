import Foundation

/// Title, outline, word count and HTML for one document. Shared by the status bar, the CLI,
/// Shortcuts and Spotlight so none of them reimplements the renderer or the word count.
public enum DocumentIndex {
    /// Plain text indexed for Spotlight. Longer documents are truncated here.
    public static let spotlightByteLimit = 100_000

    /// How much of the start of a document `title` renders to find its first heading.
    public static let titleSearchLength = 64 * 1024

    /// The first heading, or the file name without its extension when the document has none.
    /// Only the start of the document is rendered: a 10 MB file costs no more than a short one.
    public static func title(of markdown: String, fileName: String) -> String {
        if let heading = MarkdownRenderer.render(String(start(of: markdown))).headings.first(where: { !$0.title.isEmpty }) {
            return heading.title
        }
        return (fileName as NSString).deletingPathExtension
    }

    /// The document up to the last line break within `titleSearchLength` characters. Blocks
    /// before the cut parse as they do in the whole document.
    static func start(of markdown: String) -> Substring {
        guard let cut = markdown.index(markdown.startIndex, offsetBy: titleSearchLength, limitedBy: markdown.endIndex),
              cut < markdown.endIndex else { return markdown[...] }
        let lineEnd = markdown[..<cut].lastIndex(where: \.isNewline) ?? cut
        return markdown[..<lineEnd]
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
        let utf8 = markdown.utf8
        guard utf8.count > spotlightByteLimit else { return markdown }
        // Back up to the start of a character; never copies the rest of a large document.
        var end = utf8.index(utf8.startIndex, offsetBy: spotlightByteLimit)
        while end > utf8.startIndex, (utf8[end] & 0xC0) == 0x80 { end = utf8.index(before: end) }
        return String(decoding: utf8[..<end], as: UTF8.self)
    }
}
