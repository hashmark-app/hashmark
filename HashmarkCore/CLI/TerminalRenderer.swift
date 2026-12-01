import Foundation
import cmark_gfm
import cmark_gfm_extensions

/// Renders Markdown for a terminal (`hashmark cat`), from the same cmark-gfm parse (and GFM
/// extensions) as the preview. Styled output uses ANSI styles, 256 colors for highlighted code,
/// and OSC 8 hyperlinks; plain output is the same layout as text only, with link targets written
/// out, for pipes and NO_COLOR.
public enum TerminalRenderer {
    public struct Options: Equatable {
        /// ANSI styles and OSC 8 links.
        public var styled: Bool
        /// Wrap paragraphs at this many columns (nil: don't wrap).
        public var width: Int?
        /// Show YAML front matter (dimmed when styled); hidden by default.
        public var frontMatter: Bool

        public init(styled: Bool, width: Int?, frontMatter: Bool = false) {
            self.styled = styled
            self.width = width
            self.frontMatter = frontMatter
        }
    }

    public static func render(_ markdown: String, options: Options) -> String {
        _ = MarkdownRenderer.ensureExtensionsRegistered
        var (frontMatter, body) = splitFrontMatter(markdown)
        let cmarkOptions = CMARK_OPT_FOOTNOTES | CMARK_OPT_VALIDATE_UTF8 | CMARK_OPT_SMART | CMARK_OPT_UNSAFE
        guard let parser = cmark_parser_new(cmarkOptions) else { return markdown }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "autolink", "tasklist"] {
            if let ext = cmark_find_syntax_extension(name) { cmark_parser_attach_syntax_extension(parser, ext) }
        }
        body.withUTF8 { buffer in
            guard let base = buffer.baseAddress, buffer.count > 0 else { return }
            base.withMemoryRebound(to: CChar.self, capacity: buffer.count) { cmark_parser_feed(parser, $0, buffer.count) }
        }
        guard let document = cmark_parser_finish(parser) else { return markdown }
        defer { cmark_node_free(document) }

        let writer = Writer(options: options)
        var lines: [String] = []
        if let frontMatter, options.frontMatter {
            lines += frontMatter.split(separator: "\n", omittingEmptySubsequences: false).map {
                writer.line([Run(String($0), Style(dim: true))])
            }
            lines.append("")
        }
        lines += writer.blocks(of: document, prefix: [], firstPrefix: [])
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }

    /// YAML front matter (`---` … `---` at the very start): left out, or with `--front-matter`
    /// shown dimmed rather than parsed.
    static func splitFrontMatter(_ text: String) -> (String?, String) {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return (nil, text) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" || $0 == "---\r" }) else {
            return (nil, text)
        }
        return (lines[0...end].joined(separator: "\n"), lines[(end + 1)...].joined(separator: "\n"))
    }

    // MARK: Runs

    struct Style: Equatable {
        var bold = false, italic = false, underline = false, strike = false, dim = false
        /// 256-color foreground.
        var color: Int?

        var sgr: String {
            var codes: [String] = []
            if bold { codes.append("1") }
            if dim { codes.append("2") }
            if italic { codes.append("3") }
            if underline { codes.append("4") }
            if strike { codes.append("9") }
            if let color { codes.append("38;5;\(color)") }
            return codes.isEmpty ? "" : "\u{1B}[" + codes.joined(separator: ";") + "m"
        }
    }

    /// Text in one style (and maybe a link). "\n" alone is a hard line break.
    struct Run: Equatable {
        var text: String
        var style: Style
        var link: String?
        init(_ text: String, _ style: Style = Style(), link: String? = nil) {
            self.text = text
            self.style = style
            self.link = link
        }
    }

    // The terminal's background is unknown, so every color reads on white and on black: at
    // least 3.6:1 contrast on both (the 256-color cube's mid tones). Plain text, plain code
    // and parameters keep the terminal's own text color.
    static let headingColors = [1: 134, 2: 33, 3: 130]
    static let codeColor = 166
    static let linkColor = 32
    static let quoteColor = 244
    /// GitHub alerts, labelled as the preview labels them.
    static let alerts: [String: (title: String, icon: String, color: Int)] = [
        "NOTE": ("Note", "ⓘ", 32), "TIP": ("Tip", "✦", 28), "IMPORTANT": ("Important", "❢", 134),
        "WARNING": ("Warning", "⚠", 130), "CAUTION": ("Caution", "⊘", 160),
    ]

    // MARK: Writer

    final class Writer {
        let options: Options
        init(options: Options) { self.options = options }

        var styled: Bool { options.styled }

        /// Lines of the block children of `node`, separated by blank lines (unless `tight`).
        func blocks(of node: UnsafeMutablePointer<cmark_node>, prefix: [Run], firstPrefix: [Run], tight: Bool = false) -> [String] {
            blocks(from: cmark_node_first_child(node), prefix: prefix, firstPrefix: firstPrefix, tight: tight)
        }

        /// Lines of `first` and the blocks after it.
        func blocks(from first: UnsafeMutablePointer<cmark_node>?, prefix: [Run], firstPrefix: [Run], tight: Bool = false) -> [String] {
            var lines: [String] = []
            var child = first
            var first = true
            while let current = child {
                let rendered = block(current, prefix: prefix, firstPrefix: first ? firstPrefix : prefix)
                if !rendered.isEmpty {
                    if !first && !tight { lines.append(line(prefix, trimTrailing: true)) }
                    lines += rendered
                    first = false
                }
                child = cmark_node_next(current)
            }
            return lines
        }

        func block(_ node: UnsafeMutablePointer<cmark_node>, prefix: [Run], firstPrefix: [Run]) -> [String] {
            let type = cmark_node_get_type(node)
            let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
            switch type {
            case CMARK_NODE_PARAGRAPH:
                return wrap(inlines(of: node, Style()), prefix: prefix, firstPrefix: firstPrefix)
            case CMARK_NODE_HEADING:
                let level = Int(cmark_node_get_heading_level(node))
                var style = Style(bold: true)
                style.underline = level == 1
                style.color = styled ? TerminalRenderer.headingColors[level] : nil
                let marker = Run(String(repeating: "#", count: level) + " ", Style(dim: true))
                return wrap([marker] + inlines(of: node, style), prefix: prefix, firstPrefix: firstPrefix)
            case CMARK_NODE_BLOCK_QUOTE:
                if let alert = alert(in: node) { return callout(node, alert, prefix: prefix, firstPrefix: firstPrefix) }
                let bar = Run(styled ? "│ " : "> ", Style(dim: true, color: styled ? TerminalRenderer.quoteColor : nil))
                return blocks(of: node, prefix: prefix + [bar], firstPrefix: firstPrefix + [bar])
            case CMARK_NODE_LIST:
                return list(node, prefix: prefix, firstPrefix: firstPrefix)
            case CMARK_NODE_CODE_BLOCK:
                return codeBlock(node, prefix: prefix, firstPrefix: firstPrefix)
            case CMARK_NODE_THEMATIC_BREAK:
                let width = min(options.width ?? 40, 40) - visibleWidth(prefix)
                return [line(firstPrefix + [Run(styled ? String(repeating: "─", count: max(3, width)) : "---", Style(dim: true))])]
            case CMARK_NODE_HTML_BLOCK:
                let html = literal(node).trimmingCharacters(in: .newlines)
                return html.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map {
                    line(($0.offset == 0 ? firstPrefix : prefix) + [Run(String($0.element), Style(dim: true))])
                }
            default:
                if typeName == "table" { return table(node, prefix: prefix, firstPrefix: firstPrefix) }
                // Anything else with block children (footnote definitions…).
                return blocks(of: node, prefix: prefix, firstPrefix: firstPrefix)
            }
        }

        // MARK: Callouts

        /// A GitHub alert: `> [!TIP]` (NOTE, TIP, IMPORTANT, WARNING, CAUTION) alone on the quote's
        /// first line, as the app recognizes it. Its type, and the first inline after that line.
        func alert(in quote: UnsafeMutablePointer<cmark_node>) -> (type: String, rest: UnsafeMutablePointer<cmark_node>?)? {
            guard let paragraph = cmark_node_first_child(quote), cmark_node_get_type(paragraph) == CMARK_NODE_PARAGRAPH else { return nil }
            var text = ""
            var node = cmark_node_first_child(paragraph)
            while let current = node, cmark_node_get_type(current) == CMARK_NODE_TEXT {
                text += literal(current)
                node = cmark_node_next(current)
            }
            if let current = node, cmark_node_get_type(current) != CMARK_NODE_SOFTBREAK, cmark_node_get_type(current) != CMARK_NODE_LINEBREAK {
                return nil // more on the marker's line
            }
            let marker = text.trimmingCharacters(in: .whitespaces)
            guard marker.hasPrefix("[!"), marker.hasSuffix("]") else { return nil }
            let type = marker.dropFirst(2).dropLast().uppercased()
            guard TerminalRenderer.alerts[type] != nil else { return nil }
            return (type, node.flatMap { cmark_node_next($0) })
        }

        /// The alert as a labelled callout: a bar in its color, its icon and title, its content.
        func callout(_ quote: UnsafeMutablePointer<cmark_node>, _ alert: (type: String, rest: UnsafeMutablePointer<cmark_node>?),
                     prefix: [Run], firstPrefix: [Run]) -> [String] {
            let info = TerminalRenderer.alerts[alert.type]!
            let bar = Run(styled ? "│ " : "> ", Style(color: styled ? info.color : nil))
            let title = Run(styled ? "\(info.icon) \(info.title)" : info.title, Style(bold: true, color: styled ? info.color : nil))
            var lines = [line(firstPrefix + [bar, title])]
            let inner = prefix + [bar]
            // The rest of the first paragraph, after the marker's line.
            var runs: [Run] = []
            var node = alert.rest
            while let current = node {
                runs += inline(current, Style(), link: nil)
                node = cmark_node_next(current)
            }
            if !runs.isEmpty { lines += wrap(runs, prefix: inner, firstPrefix: inner) }
            // The quote's other blocks.
            if let paragraph = cmark_node_first_child(quote), let next = cmark_node_next(paragraph) {
                if !runs.isEmpty { lines.append(line(inner, trimTrailing: true)) }
                lines += blocks(from: next, prefix: inner, firstPrefix: inner)
            }
            return lines
        }

        func list(_ node: UnsafeMutablePointer<cmark_node>, prefix: [Run], firstPrefix: [Run]) -> [String] {
            let ordered = cmark_node_get_list_type(node) == CMARK_ORDERED_LIST
            var number = Int(cmark_node_get_list_start(node))
            let tight = cmark_node_get_list_tight(node) != 0
            // How deep this list is nested in other lists (for alternating bullets).
            var depth = 0
            var parent = cmark_node_parent(node)
            while let current = parent {
                if cmark_node_get_type(current) == CMARK_NODE_LIST { depth += 1 }
                parent = cmark_node_parent(current)
            }
            var lines: [String] = []
            var item = cmark_node_first_child(node)
            var first = true
            while let current = item {
                let typeName = cmark_node_get_type_string(current).map { String(cString: $0) } ?? ""
                let isTask = typeName == "tasklist"
                let checkbox = !isTask ? "" : cmark_gfm_extensions_get_tasklist_item_checked(current)
                    ? (styled ? "☑ " : "[x] ") : (styled ? "☐ " : "[ ] ")
                let marker: String
                if ordered {
                    marker = "\(number). " + checkbox
                    number += 1
                } else if isTask {
                    marker = checkbox // a task item shows its checkbox in place of the bullet
                } else {
                    marker = styled ? (depth % 2 == 0 ? "• " : "◦ ") : "- "
                }
                let markerRun = Run(marker, Style(dim: !ordered && !isTask && styled, color: nil))
                let indent = Run(String(repeating: " ", count: marker.count))
                if !first && !tight { lines.append(line(prefix, trimTrailing: true)) }
                lines += blocks(of: current, prefix: prefix + [indent], firstPrefix: (first ? firstPrefix : prefix) + [markerRun], tight: tight)
                first = false
                item = cmark_node_next(current)
            }
            return lines
        }

        func codeBlock(_ node: UnsafeMutablePointer<cmark_node>, prefix: [Run], firstPrefix: [Run]) -> [String] {
            let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
            let language = info.split(separator: " ").first.map(String.init) ?? ""
            var code = literal(node)
            if code.hasSuffix("\n") { code.removeLast() }
            let indent = Run(styled ? "  " : "    ")
            var lines: [String] = []
            var first = true
            if styled && !language.isEmpty {
                lines.append(line(firstPrefix + [indent, Run(language, Style(dim: true))]))
                first = false
            }
            let highlighted: [[Run]]
            if styled, !language.isEmpty, let html = ScriptEngine.shared.highlight(code, language: language) {
                highlighted = HighlightedCode.runs(fromHTML: html)
            } else {
                let style = Style(color: styled ? TerminalRenderer.codeColor : nil)
                highlighted = code.split(separator: "\n", omittingEmptySubsequences: false).map { [Run(String($0), style)] }
            }
            for runs in highlighted {
                lines.append(line((first ? firstPrefix : prefix) + [indent] + runs, trimTrailing: true))
                first = false
            }
            return lines
        }

        func table(_ node: UnsafeMutablePointer<cmark_node>, prefix: [Run], firstPrefix: [Run]) -> [String] {
            var rows: [[[Run]]] = []
            var row = cmark_node_first_child(node)
            while let currentRow = row {
                let header = rows.isEmpty
                var cells: [[Run]] = []
                var cell = cmark_node_first_child(currentRow)
                while let currentCell = cell {
                    cells.append(inlines(of: currentCell, Style(bold: header)))
                    cell = cmark_node_next(currentCell)
                }
                rows.append(cells)
                row = cmark_node_next(currentRow)
            }
            let columns = rows.map(\.count).max() ?? 0
            guard columns > 0 else { return [] }
            var alignments = [UInt8](repeating: 0, count: columns)
            if let raw = cmark_gfm_extensions_get_table_alignments(node) {
                for i in 0..<columns { alignments[i] = raw[i] }
            }
            var widths = [Int](repeating: 0, count: columns)
            for cells in rows { for (i, cell) in cells.enumerated() { widths[i] = max(widths[i], visibleWidth(cell)) } }
            let bar = Run(styled ? "│" : "|", Style(dim: true))
            func rendered(_ cells: [[Run]]) -> [Run] {
                var runs: [Run] = []
                for i in 0..<columns {
                    let cell = i < cells.count ? cells[i] : []
                    let pad = widths[i] - visibleWidth(cell)
                    let (left, right): (Int, Int)
                    switch alignments[i] {
                    case UInt8(ascii: "r"): (left, right) = (pad, 0)
                    case UInt8(ascii: "c"): (left, right) = (pad / 2, pad - pad / 2)
                    default: (left, right) = (0, pad)
                    }
                    if i > 0 || !styled { runs.append(bar) }
                    runs.append(Run(" " + String(repeating: " ", count: left)))
                    runs += cell
                    runs.append(Run(String(repeating: " ", count: right) + " "))
                }
                if !styled { runs.append(bar) }
                return runs
            }
            var lines = [line(firstPrefix + rendered(rows[0]), trimTrailing: true)]
            let rule = widths.map { String(repeating: styled ? "─" : "-", count: $0 + 2) }
            lines.append(line(prefix + [Run(styled ? rule.joined(separator: "┼") : "|" + rule.joined(separator: "|") + "|", Style(dim: true))]))
            for cells in rows.dropFirst() { lines.append(line(prefix + rendered(cells), trimTrailing: true)) }
            return lines
        }

        // MARK: Inlines

        func inlines(of node: UnsafeMutablePointer<cmark_node>, _ style: Style, link: String? = nil) -> [Run] {
            var runs: [Run] = []
            var child = cmark_node_first_child(node)
            while let current = child {
                runs += inline(current, style, link: link)
                child = cmark_node_next(current)
            }
            return runs
        }

        func inline(_ node: UnsafeMutablePointer<cmark_node>, _ style: Style, link: String?) -> [Run] {
            let typeName = cmark_node_get_type_string(node).map { String(cString: $0) } ?? ""
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT: return [Run(literal(node), style, link: link)]
            case CMARK_NODE_SOFTBREAK: return [Run(" ", style, link: link)]
            case CMARK_NODE_LINEBREAK: return [Run("\n", style)]
            case CMARK_NODE_CODE:
                var code = style
                code.color = styled ? TerminalRenderer.codeColor : nil
                return [Run(styled ? literal(node) : "`" + literal(node) + "`", code, link: link)]
            case CMARK_NODE_EMPH:
                var s = style; s.italic = true
                return inlines(of: node, s, link: link)
            case CMARK_NODE_STRONG:
                var s = style; s.bold = true
                return inlines(of: node, s, link: link)
            case CMARK_NODE_LINK:
                let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                var s = style
                if styled { s.underline = true; s.color = TerminalRenderer.linkColor }
                let text = inlines(of: node, s, link: url.isEmpty ? nil : url)
                let shown = text.map(\.text).joined()
                if styled || url.isEmpty || shown == url || "mailto:" + shown == url { return text }
                return text + [Run(" (\(url))", Style(dim: true))]
            case CMARK_NODE_IMAGE:
                let url = cmark_node_get_url(node).map { String(cString: $0) } ?? ""
                let alt = inlines(of: node, style).map(\.text).joined()
                let label = "[image: \(alt.isEmpty ? url : alt)]"
                if styled { return [Run(label, Style(underline: true, dim: true), link: url.isEmpty ? nil : url)] }
                return [Run(url.isEmpty || alt.isEmpty ? label : "\(label) (\(url))", Style())]
            case CMARK_NODE_HTML_INLINE:
                return [Run(literal(node), Style(dim: true))]
            default:
                if typeName == "strikethrough" {
                    var s = style; s.strike = true
                    return styled ? inlines(of: node, s, link: link) : [Run("~~")] + inlines(of: node, s, link: link) + [Run("~~")]
                }
                if typeName == "footnote_reference" { return [Run("[^\(literal(node))]", Style(dim: true))] }
                return inlines(of: node, style, link: link)
            }
        }

        func literal(_ node: UnsafeMutablePointer<cmark_node>) -> String {
            cmark_node_get_literal(node).map { String(cString: $0) } ?? ""
        }

        // MARK: Lines

        /// Word-wraps runs to the width (minus the prefix), one line per element.
        func wrap(_ runs: [Run], prefix: [Run], firstPrefix: [Run]) -> [String] {
            let available = options.width.map { max(10, $0 - visibleWidth(prefix)) }
            var lines: [[Run]] = [[]]
            var column = 0
            func newLine() { lines.append([]); column = 0 }
            for run in runs {
                if run.text == "\n" { newLine(); continue }
                // Split into words and the spaces after them, keeping the style.
                var word = ""
                func flush(_ text: String) {
                    guard !text.isEmpty else { return }
                    let width = text.count
                    if let available, column > 0, column + width > available, !text.allSatisfy({ $0 == " " }) {
                        // Drop the trailing space before the break.
                        if var last = lines[lines.count - 1].popLast() {
                            while last.text.hasSuffix(" ") { last.text.removeLast() }
                            if !last.text.isEmpty { lines[lines.count - 1].append(last) }
                        }
                        newLine()
                    }
                    if column == 0 && text.allSatisfy({ $0 == " " }) && lines.count > 1 { return }
                    lines[lines.count - 1].append(Run(text, run.style, link: run.link))
                    column += width
                }
                for character in run.text {
                    if character == " " {
                        flush(word + " ")
                        word = ""
                    } else {
                        word.append(character)
                    }
                }
                flush(word)
            }
            return lines.enumerated().map { line(($0.offset == 0 ? firstPrefix : prefix) + $0.element, trimTrailing: true) }
        }

        /// One output line: styled with ANSI and OSC 8 links, or plain.
        func line(_ runs: [Run], trimTrailing: Bool = false) -> String {
            var runs = runs
            if trimTrailing {
                while let last = runs.last, last.text.allSatisfy({ $0 == " " }), last.link == nil { runs.removeLast() }
                if var last = runs.popLast() {
                    while last.text.hasSuffix(" ") { last.text.removeLast() }
                    runs.append(last)
                }
            }
            guard styled else { return runs.map(\.text).joined() }
            // Neighbouring runs in the same style and link are written as one.
            var merged: [Run] = []
            for run in runs where !run.text.isEmpty {
                if let last = merged.last, last.style == run.style, last.link == run.link {
                    merged[merged.count - 1].text += run.text
                } else {
                    merged.append(run)
                }
            }
            runs = merged
            var out = ""
            var openLink: String?
            for run in runs where !run.text.isEmpty {
                if run.link != openLink {
                    if openLink != nil { out += "\u{1B}]8;;\u{1B}\\" }
                    if let link = run.link { out += "\u{1B}]8;;\(link)\u{1B}\\" }
                    openLink = run.link
                }
                let sgr = run.style.sgr
                out += sgr.isEmpty ? run.text : sgr + run.text + "\u{1B}[0m"
            }
            if openLink != nil { out += "\u{1B}]8;;\u{1B}\\" }
            return out
        }

        func visibleWidth(_ runs: [Run]) -> Int { runs.reduce(0) { $0 + $1.text.count } }
    }

    // MARK: Highlighted code

    /// highlight.js HTML (`<span class="hljs-…">` and escaped text) as colored runs, by line.
    enum HighlightedCode {
        static let colors: [String: Int] = [
            "keyword": 133, "built_in": 100, "type": 100, "literal": 130, "number": 130,
            "string": 28, "regexp": 160, "symbol": 130, "title": 32, "function": 32, "class": 32,
            "comment": 244, "doc": 244, "meta": 244, "attr": 31, "attribute": 31, "property": 31,
            "variable": 31, "tag": 32, "name": 32, "selector-tag": 32,
            "selector-class": 100, "selector-id": 100, "addition": 28, "deletion": 160,
        ]

        static func runs(fromHTML html: String) -> [[Run]] {
            var lines: [[Run]] = [[]]
            var classes: [String] = []
            var text = ""
            func style() -> Style {
                for name in classes.reversed() {
                    let key = name.replacingOccurrences(of: "hljs-", with: "").split(separator: " ").first.map(String.init) ?? ""
                    if let color = colors[key] ?? colors[key.split(separator: ".").first.map(String.init) ?? ""] {
                        return Style(color: color)
                    }
                }
                return Style() // the terminal's text color
            }
            func flush() {
                guard !text.isEmpty else { return }
                let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
                for (i, part) in parts.enumerated() {
                    if i > 0 { lines.append([]) }
                    if !part.isEmpty { lines[lines.count - 1].append(Run(String(part), style())) }
                }
                text = ""
            }
            var rest = html[...]
            while let lt = rest.firstIndex(of: "<") {
                text += unescape(rest[..<lt])
                guard let gt = rest[lt...].firstIndex(of: ">") else { break }
                let tag = rest[lt...gt]
                flush()
                if tag.hasPrefix("</") {
                    _ = classes.popLast()
                } else if let start = tag.range(of: "class=\"")?.upperBound, let end = tag[start...].firstIndex(of: "\"") {
                    classes.append(String(tag[start..<end]))
                } else {
                    classes.append("")
                }
                rest = rest[rest.index(after: gt)...]
            }
            text += unescape(rest)
            flush()
            return lines
        }

        static func unescape(_ s: Substring) -> String {
            guard s.contains("&") else { return String(s) }
            return s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#x27;", with: "'")
                .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
        }
    }
}
