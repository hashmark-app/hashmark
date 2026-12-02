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

    /// The status bar's counts (`TextStatistics`).
    public static func statistics(of text: String) -> (words: Int, characters: Int, readingMinutes: Int) {
        TextStatistics.compute(text)
    }

    public static func headings(of text: String, frontMatter: Bool) -> [OutlineHeading] {
        MarkdownRenderer.render(text, options: RenderOptions(showFrontMatter: frontMatter)).headings
    }

    public static func htmlFragment(of text: String, frontMatter: Bool) -> String {
        MarkdownRenderer.render(text, options: RenderOptions(showFrontMatter: frontMatter)).html
    }

    /// A self-contained page: scripts forbidden, and nothing loaded from outside it (math fonts
    /// are inside it; only inline `data:` images show). The Quick Look page.
    public static func htmlPage(of text: String, frontMatter: Bool, title: String) -> String {
        let body = htmlFragment(of: text, frontMatter: frontMatter)
        return PreviewTemplate.html(allowRemoteImages: false, body: body, title: title, quickLook: true)
    }

    public static func terminalText(_ text: String, styled: Bool, width: Int?, frontMatter: Bool) -> String {
        TerminalRenderer.render(text, options: .init(styled: styled, width: width, frontMatter: frontMatter))
    }
}
