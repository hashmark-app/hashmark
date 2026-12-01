import Foundation

/// Read-only facts about one Markdown document: the outline, counts, terminal text, and
/// sanitized HTML. Shared by the CLI subcommands and the MCP tools, so both speak the same
/// document. Nothing here writes a file or opens a network connection.
public enum CLIDocument {
    public struct Loaded: Equatable {
        public var text: String
        /// The path that was read, or nil for standard input.
        public var path: String?
    }

    /// Words as a reader sees them: markdown syntax is not counted, and neither are the
    /// targets of links and images. Same rule as the status bar (230 words a minute).
    public static func statistics(of text: String) -> (words: Int, characters: Int, readingMinutes: Int) {
        let words = countWords(text)
        let minutes = words == 0 ? 0 : max(1, Int((Double(words) / Double(CLIJSON.readingWordsPerMinute)).rounded(.up)))
        return (words, text.count, minutes)
    }

    /// Words as a reader sees them: markdown syntax (`#`, `*`, `-`, `|`…) isn't counted,
    /// and the targets of links and images aren't either.
    public static func countWords(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var visible = text
        if visible.contains("](") {
            visible = visible.replacingOccurrences(of: #"\]\([^)\s]*(\s+"[^"]*")?\)"#, with: "]", options: .regularExpression)
        }
        var count = 0
        let ns = visible as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    public static func headings(of text: String, frontMatter: Bool) -> [OutlineHeading] {
        MarkdownRenderer.render(text, options: RenderOptions(showFrontMatter: frontMatter)).headings
    }

    public static func htmlFragment(of text: String, frontMatter: Bool) -> String {
        MarkdownRenderer.render(text, options: RenderOptions(showFrontMatter: frontMatter)).html
    }

    /// A standalone page: the preview shell with scripts forbidden and no network.
    public static func htmlPage(of text: String, frontMatter: Bool, title: String) -> String {
        let body = htmlFragment(of: text, frontMatter: frontMatter)
        return PreviewTemplate.html(allowRemoteImages: false, body: body, title: title, forExport: false)
    }

    public static func terminalText(_ text: String, styled: Bool, width: Int?, frontMatter: Bool) -> String {
        TerminalRenderer.render(text, options: .init(styled: styled, width: width, frontMatter: frontMatter))
    }
}
