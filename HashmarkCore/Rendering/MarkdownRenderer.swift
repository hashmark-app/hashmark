import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Result of rendering a markdown document.
public struct RenderedMarkdown: Equatable {
    /// Sanitized HTML fragment, safe to insert into the preview document body.
    public let html: String
    /// 1-based source line numbers of every GFM task list item (`- [ ] …`).
    public let taskLines: Set<Int>
    /// Headings in document order (for the outline sidebar).
    public var headings: [OutlineHeading] = []
    /// Mermaid diagrams that still need rendering (see `MermaidRenderer`).
    public var pendingDiagrams: [String] = []
}

/// Choices that change what the rendered page shows.
public struct RenderOptions: Equatable {
    /// YAML front matter is metadata: hidden unless the user asks to see it (View ▸ Show Front Matter).
    public var showFrontMatter = false
    public init(showFrontMatter: Bool = false) { self.showFrontMatter = showFrontMatter }
}

public struct OutlineHeading: Equatable, Hashable {
    public let level: Int
    public let title: String
    /// 1-based source line.
    public let line: Int
    /// The heading's HTML id (anchor), if any.
    public let anchor: String

    public init(level: Int, title: String, line: Int, anchor: String) {
        self.level = level
        self.title = title
        self.line = line
        self.anchor = anchor
    }
}

/// Converts GitHub Flavored Markdown into sanitized HTML.
///
/// Pipeline: cmark-gfm (tables, strikethrough, autolinks, task lists, footnotes)
/// produces raw HTML with `data-sourcepos` attributes, then `HTMLSanitizer`
/// re-parses it with an HTML5 parser and rebuilds it from an allowlist.
/// Nothing produced by cmark is ever inserted into the page unsanitized.
public enum MarkdownRenderer {
    private static let extensionNames = ["table", "strikethrough", "autolink", "tasklist"]
    private static let registerOnce: Void = { cmark_gfm_core_extensions_ensure_registered() }()

    public static func render(_ markdown: String, options: RenderOptions = RenderOptions()) -> RenderedMarkdown {
        let preprocessed = MarkdownPreprocessor.process(markdown)
        let (rawHTML, taskLines) = renderUnsanitized(preprocessed.source)
        let output = HTMLSanitizer.sanitizeDocument(rawHTML, taskLines: taskLines, preprocessed: preprocessed)
        // Front matter lines are always blanked before parsing (so they never render as
        // markdown); the table is only added when the user wants to see it.
        let frontMatter = options.showFrontMatter ? (preprocessed.frontMatter.map(frontMatterHTML) ?? "") : ""
        return RenderedMarkdown(html: frontMatter + output.html, taskLines: taskLines,
                                headings: output.headings, pendingDiagrams: output.pendingDiagrams)
    }

    /// GitHub shows YAML front matter as a table (simple `key: value` lines) or as code.
    public static func frontMatterHTML(_ yaml: String) -> String {
        let lines = yaml.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let pairs: [(String, String)] = lines.compactMap { line in
            guard let first = line.first, !first.isWhitespace, first != "-", first != "#",
                  let colon = line.firstIndex(of: ":") else { return nil }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q {
                value = String(value.dropFirst().dropLast())
            }
            return key.isEmpty ? nil : (key, value)
        }
        if !lines.isEmpty, pairs.count == lines.count {
            var html = "<table class=\"mdr-front-matter\" data-line=\"1\"><thead><tr>"
            html += pairs.map { "<th>" + HTMLSanitizer.escapeText($0.0) + "</th>" }.joined()
            html += "</tr></thead><tbody><tr>"
            html += pairs.map { "<td>" + HTMLSanitizer.escapeText($0.1) + "</td>" }.joined()
            return html + "</tr></tbody></table>"
        }
        let code = ScriptEngine.shared.highlight(yaml, language: "yaml") ?? HTMLSanitizer.escapeText(yaml)
        return "<pre class=\"mdr-front-matter\" data-line=\"1\"><code class=\"language-yaml hljs\">" + code + "</code></pre>"
    }

    /// Stack size for render threads. Hostile documents can nest very deeply; GCD
    /// worker threads only have 512 KB, so rendering runs on dedicated threads.
    public static let renderStackSize = 64 * 1024 * 1024

    /// Renders on a background thread with a large stack; `completion` runs on that thread.
    public static func renderInBackground(_ markdown: String, options: RenderOptions = RenderOptions(),
                                   completion: @escaping (RenderedMarkdown) -> Void) {
        let thread = Thread { completion(render(markdown, options: options)) }
        thread.stackSize = renderStackSize
        thread.qualityOfService = .userInitiated
        thread.name = "Hashmark.render"
        thread.start()
    }

    /// Renders synchronously, but on a large-stack thread.
    public static func renderSafely(_ markdown: String, options: RenderOptions = RenderOptions()) -> RenderedMarkdown {
        let semaphore = DispatchSemaphore(value: 0)
        var result = RenderedMarkdown(html: "", taskLines: [])
        renderInBackground(markdown, options: options) { rendered in
            result = rendered
            semaphore.signal()
        }
        semaphore.wait()
        return result
    }

    /// Raw cmark-gfm output. Contains any HTML the author wrote, unfiltered —
    /// must never be displayed without going through `HTMLSanitizer`.
    public static func renderUnsanitized(_ markdown: String) -> (html: String, taskLines: Set<Int>) {
        _ = registerOnce
        // UNSAFE keeps the author's raw HTML so the sanitizer can apply a precise
        // allowlist (instead of cmark dropping all of it). SOURCEPOS lets us map
        // task checkboxes and scroll positions back to source lines.
        // SMART: typographic quotes, en/em dashes and ellipses in prose (never in code).
        let options = CMARK_OPT_SOURCEPOS | CMARK_OPT_UNSAFE | CMARK_OPT_FOOTNOTES | CMARK_OPT_VALIDATE_UTF8 | CMARK_OPT_SMART

        guard let parser = cmark_parser_new(options) else { return ("", []) }
        defer { cmark_parser_free(parser) }

        for name in extensionNames {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }

        var source = markdown
        source.withUTF8 { buf in
            guard let base = buf.baseAddress, buf.count > 0 else { return }
            base.withMemoryRebound(to: CChar.self, capacity: buf.count) { ptr in
                cmark_parser_feed(parser, ptr, buf.count)
            }
        }

        guard let document = cmark_parser_finish(parser) else { return ("", []) }
        defer { cmark_node_free(document) }

        var taskLines = Set<Int>()
        if let iterator = cmark_iter_new(document) {
            while true {
                let event = cmark_iter_next(iterator)
                if event == CMARK_EVENT_DONE { break }
                guard event == CMARK_EVENT_ENTER, let node = cmark_iter_get_node(iterator) else { continue }
                if let typeName = cmark_node_get_type_string(node), String(cString: typeName) == "tasklist" {
                    taskLines.insert(Int(cmark_node_get_start_line(node)))
                }
            }
            cmark_iter_free(iterator)
        }

        guard let cString = cmark_render_html(document, options, cmark_parser_get_syntax_extensions(parser)) else {
            return ("", taskLines)
        }
        defer { free(cString) }
        return (String(cString: cString), taskLines)
    }
}
