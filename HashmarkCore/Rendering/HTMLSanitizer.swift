import Foundation
import SwiftSoup

/// Allowlist-based HTML sanitizer.
///
/// The input is parsed with an HTML5-compliant parser (SwiftSoup) and a brand new
/// document is serialized from the parse tree. Only allowlisted elements and
/// attributes survive; every text node and attribute value is re-escaped, so the
/// output contains no markup the sanitizer did not write itself.
///
/// Notably it never emits: scripts, event-handler attributes, `style` (CSS can
/// exfiltrate data and load resources), forms, frames, embedded objects, media,
/// SVG/MathML (foreign-content parser differentials), `<meta>`/`<base>`/`<link>`,
/// `srcset`, `ping`, or any URL whose scheme is not explicitly allowed.
public enum HTMLSanitizer {

    // MARK: Policy

    public static let allowedTags: Set<String> = [
        "a", "abbr", "b", "bdi", "bdo", "blockquote", "br", "caption", "center", "cite", "code",
        "col", "colgroup", "dd", "del", "details", "dfn", "div", "dl", "dt", "em", "figcaption",
        "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "i", "img", "input", "ins", "kbd",
        "li", "mark", "ol", "p", "pre", "q", "rp", "rt", "ruby", "s", "samp", "section", "small",
        "span", "strike", "strong", "sub", "summary", "sup", "table", "tbody", "td", "tfoot", "th",
        "thead", "tr", "tt", "u", "ul", "var", "wbr",
    ]

    /// Elements removed together with everything inside them.
    public static let droppedWithContent: Set<String> = [
        "script", "style", "template", "noscript", "iframe", "frame", "frameset", "object",
        "embed", "applet", "param", "audio", "video", "source", "track", "canvas", "svg", "math",
        "textarea", "select", "option", "optgroup", "datalist", "button", "title", "head", "meta",
        "link", "base", "xmp", "plaintext", "noembed", "noframes", "portal", "fencedframe",
        "map", "area", "dialog", "slot", "search", "selectedcontent",
    ]

    public static let voidTags: Set<String> = ["br", "hr", "img", "input", "wbr", "col"]

    public static let blockTagsWithLine: Set<String> = [
        "p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "ul", "ol", "blockquote", "pre", "table",
        "hr", "div", "section", "tr", "dl", "details",
    ]

    /// Element ids reserved for the preview template; author content may not use them.
    public static let reservedIDPrefix = "mdr-"

    private static let maxDepth = 200

    // MARK: Entry point

    public static func sanitize(_ html: String, taskLines: Set<Int> = []) -> String {
        sanitizeDocument(html, taskLines: taskLines).html
    }

    public struct Output {
        public var html: String
        public var headings: [OutlineHeading]
        /// Mermaid sources that have not been rendered yet.
        public var pendingDiagrams: [String]
    }

    public static func sanitizeDocument(_ html: String, taskLines: Set<Int> = [],
                                 preprocessed: PreprocessedMarkdown? = nil, eagerMathLimit: Int? = nil) -> Output {
        guard !html.isEmpty,
              let document = try? SwiftSoup.parseBodyFragment(limitNesting(html)),
              let body = document.body() else { return Output(html: "", headings: [], pendingDiagrams: []) }
        defer { dismantle(document) }
        var context = Context(taskLines: taskLines, preprocessed: preprocessed)
        context.eagerMathLimit = eagerMathLimit
        var output = ""
        output.reserveCapacity(html.utf8.count + html.utf8.count / 4)
        // Iterative depth-first walk: no recursion, so hostile nesting can never
        // overflow the stack regardless of which thread renders.
        enum Work { case node(Node, Int), close(String, leavesCode: Bool) }
        var stack: [Work] = body.getChildNodes().reversed().map { .node($0, 0) }
        while let work = stack.popLast() {
            switch work {
            case .close(let tag, let leavesCode):
                output += tag
                if leavesCode { context.codeDepth -= 1 }
            case .node(let node, let depth):
                let (children, close) = open(node, depth: depth, context: &context, into: &output)
                if let close {
                    let entersCode = (node as? Element).map { codeTags.contains($0.tagNameNormal()) } ?? false
                    if entersCode { context.codeDepth += 1 }
                    stack.append(.close(close, leavesCode: entersCode))
                }
                for child in children.reversed() { stack.append(.node(child, depth + 1)) }
            }
        }
        return Output(html: output, headings: context.headings, pendingDiagrams: context.pendingDiagrams)
    }

    /// Inside these, text is literal: no emoji shortcodes, no math.
    private static let codeTags: Set<String> = ["code", "pre", "kbd", "samp", "tt"]

    public static let maxParseDepth = 256
    private static let voidTagBytes: Set<[UInt8]> = Set([
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source",
        "track", "wbr", "keygen", "frame", "isindex", "basefont", "bgsound",
    ].map { Array($0.utf8) })

    /// Resource limit applied *before* HTML parsing: HTML5 tree construction is
    /// super-linear in nesting depth, so a hostile document with hundreds of
    /// thousands of nested tags could stall rendering. Tags opened beyond
    /// `maxDepth` (and their matching end tags) are dropped.
    ///
    /// This is a cheap approximation of tag structure, not a security boundary:
    /// whatever it produces is still fully parsed and sanitized afterwards.
    public static func limitNesting(_ html: String, maxDepth: Int = maxParseDepth) -> String {
        let bytes = Array(html.utf8)
        let count = bytes.count
        func isAlpha(_ b: UInt8) -> Bool { (b >= 65 && b <= 90) || (b >= 97 && b <= 122) }
        func isNameByte(_ b: UInt8) -> Bool { isAlpha(b) || (b >= 48 && b <= 57) || b == 45 }

        var out = [UInt8]()
        out.reserveCapacity(count)
        var depth = 0
        var skipped = 0
        var changed = false
        var i = 0
        while i < count {
            let b = bytes[i]
            guard b == 60, i + 1 < count else { out.append(b); i += 1; continue } // '<'
            let isClose = bytes[i + 1] == 47 // '/'
            let nameStart = isClose ? i + 2 : i + 1
            guard nameStart < count, isAlpha(bytes[nameStart]) else { out.append(b); i += 1; continue }
            var nameEnd = nameStart
            while nameEnd < count, isNameByte(bytes[nameEnd]) { nameEnd += 1 }
            var tagEnd = nameEnd
            while tagEnd < count, bytes[tagEnd] != 62 { tagEnd += 1 } // '>'
            let end = min(tagEnd + 1, count)
            let name = bytes[nameStart..<nameEnd].map { $0 | 0x20 }
            let selfClosing = tagEnd > 0 && tagEnd < count && bytes[tagEnd - 1] == 47

            var keep = true
            if isClose {
                if skipped > 0 { skipped -= 1; keep = false } else if depth > 0 { depth -= 1 }
            } else if !voidTagBytes.contains(name) && !selfClosing {
                if depth >= maxDepth { skipped += 1; keep = false } else { depth += 1 }
            }
            if keep { out.append(contentsOf: bytes[i..<end]) } else { changed = true }
            i = end
        }
        return changed ? String(decoding: out, as: UTF8.self) : html
    }

    /// SwiftSoup releases trees recursively (parent → children deinit chain), which
    /// overflows the stack on hostile, deeply nested markup. Detach every node
    /// iteratively so each node is freed with no children attached.
    private static func dismantle(_ root: Node) {
        var stack: [Node] = [root]
        var all: [Node] = []
        while let node = stack.popLast() {
            all.append(node)
            stack.append(contentsOf: node.getChildNodes())
        }
        for node in all {
            _ = (node as? Element)?.empty()
        }
        // `all` is released here; no node has children any more, so no deep recursion.
    }

    private struct Context {
        let taskLines: Set<Int>
        let preprocessed: PreprocessedMarkdown?
        var usedIDs = Set<String>()
        var codeDepth = 0
        var headings: [OutlineHeading] = []
        var pendingDiagrams: [String] = []
        /// Math rendered so far, and how many to render before leaving placeholders (nil: all).
        var mathRendered = 0
        var eagerMathLimit: Int?
        /// Text nodes whose content is replaced (GitHub alert markers removed).
        var textOverrides: [ObjectIdentifier: String] = [:]
        /// Elements skipped entirely (a paragraph that held only an alert marker).
        var skipped = Set<ObjectIdentifier>()

        init(taskLines: Set<Int>, preprocessed: PreprocessedMarkdown?) {
            self.taskLines = taskLines
            self.preprocessed = preprocessed
        }
    }

    // MARK: Serialization

    /// Emits the opening markup for `node` and returns the children still to be
    /// processed plus the closing markup (if any).
    private static func open(_ node: Node, depth: Int, context: inout Context,
                             into out: inout String) -> (children: ArraySlice<Node>, close: String?) {
        if let text = node as? TextNode {
            let raw = context.textOverrides[ObjectIdentifier(text)] ?? text.getWholeText()
            out += renderText(raw, context: &context)
            return ([], nil)
        }
        guard let element = node as? Element else {
            // Comments, DataNodes (script/style bodies), doctypes, processing instructions.
            return ([], nil)
        }
        if context.skipped.contains(ObjectIdentifier(element)) { return ([], nil) }
        let tag = element.tagNameNormal()

        if tag == "video" {
            // Only a remote http(s) or local relative video, re-emitted with fixed, safe attributes.
            var source = attr(element, "src")
            if source.isEmpty, let child = element.children().array().first(where: { $0.tagNameNormal() == "source" }) {
                source = attr(child, "src")
            }
            if let url = remoteVideoURL(source) {
                out += videoMarkup(url, loop: element.hasAttr("loop"), muted: element.hasAttr("muted"))
            } else if let url = localVideoURL(source) {
                out += videoMarkup(url, local: true, loop: element.hasAttr("loop"), muted: element.hasAttr("muted"))
            }
            return ([], nil)
        }

        if tag == "pre", depth < maxDepth, let rendered = renderCodeBlock(element, context: &context) {
            out += rendered
            return ([], nil)
        }

        if tag == "blockquote", depth < maxDepth, let alert = alertType(of: element, context: &context) {
            let line = sourceLine(of: element).map { " data-line=\"\($0)\"" } ?? ""
            out += "<div class=\"markdown-alert markdown-alert-\(alert.lowercased())\"\(line)>"
            out += "<p class=\"markdown-alert-title\">\(alert.prefix(1) + alert.dropFirst().lowercased())</p>"
            return (element.getChildNodes()[...], "</div>")
        }

        if droppedWithContent.contains(tag) { return ([], nil) }

        guard depth < maxDepth else {
            // Pathologically deep markup: keep the text, drop the structure.
            if let text = try? element.text() { out += escapeText(text) }
            return ([], nil)
        }

        guard allowedTags.contains(tag) else {
            // Unknown or disallowed but harmless wrapper: keep its children.
            return (element.getChildNodes()[...], nil)
        }

        if tag == "input" {
            // Only checkboxes; never interactive unless created by the task-list renderer.
            if attr(element, "type").lowercased() == "checkbox" {
                out += "<input type=\"checkbox\" disabled"
                if element.hasAttr("checked") { out += " checked" }
                out += ">"
            }
            return ([], nil)
        }

        var attributes = sanitizedAttributes(of: element, tag: tag, context: &context)

        if tag == "p", let url = bareVideoLink(in: element) {
            let line = sourceLine(of: element).map { " data-line=\"\($0)\"" } ?? ""
            out += "<p\(line)>" + videoMarkup(url) + "</p>"
            return ([], nil)
        }

        if tag == "img", let url = remoteVideoURL(attr(element, "src")) {
            out += videoMarkup(url)
            return ([], nil)
        }
        if tag == "img", let url = localVideoURL(attr(element, "src")) {
            out += videoMarkup(url, local: true)
            return ([], nil)
        }

        if tag == "img" {
            guard let src = attributes.first(where: { $0.name == "src" }) , !src.value.isEmpty else {
                let alt = attr(element, "alt")
                if !alt.isEmpty { out += escapeText(alt) }
                return ([], nil)
            }
            attributes.append(("referrerpolicy", "no-referrer"))
        }

        if tag == "a", attributes.contains(where: { $0.name == "href" }) {
            attributes.append(("rel", "noopener noreferrer nofollow"))
        }

        // Task list handling: a list item is only a task item if cmark's AST said
        // so for that exact source line.
        var taskCheckboxOwner = false
        if tag == "li", let line = sourceLine(of: element), context.taskLines.contains(line),
           firstMeaningfulChild(of: element).map(isCheckboxInput) == true {
            taskCheckboxOwner = true
            addClass("task-list-item", to: &attributes)
        }
        if (tag == "ul" || tag == "ol"), element.children().array().contains(where: { li in
            li.tagNameNormal() == "li" && (sourceLine(of: li).map(context.taskLines.contains) ?? false)
        }) {
            addClass("contains-task-list", to: &attributes)
        }

        if tag.count == 2, tag.hasPrefix("h"), let level = tag.last?.wholeNumberValue, (1...6).contains(level) {
            let title = plainText(of: element, context: context)
            if !attributes.contains(where: { $0.name == "id" }) {
                let slug = uniqueID(slugify(title), context: &context)
                if !slug.isEmpty { attributes.append(("id", slug)) }
            }
            if let line = sourceLine(of: element), context.headings.count < 5_000 {
                let anchor = attributes.first(where: { $0.name == "id" })?.value ?? ""
                context.headings.append(OutlineHeading(level: level, title: String(title.prefix(300)), line: line, anchor: anchor))
            }
        }

        out += "<" + tag
        for (name, value) in attributes {
            out += " " + name + "=\"" + escapeAttribute(value) + "\""
        }
        out += ">"

        if voidTags.contains(tag) { return ([], nil) }

        var children = element.getChildNodes()[...]
        if taskCheckboxOwner {
            // Drop leading whitespace and the cmark-generated checkbox, emit our own.
            while let first = children.first, let text = first as? TextNode, text.isBlank() {
                children = children.dropFirst()
            }
            if let checkbox = children.first as? Element {
                children = children.dropFirst()
                let line = sourceLine(of: element)!
                out += "<input type=\"checkbox\" class=\"task-list-item-checkbox\" data-task-line=\"\(line)\""
                if checkbox.hasAttr("checked") { out += " checked" }
                out += ">"
            }
        }
        return (children, "</" + tag + ">")
    }

    // MARK: Attributes

    private typealias Attr = (name: String, value: String)

    private static func sanitizedAttributes(of element: Element, tag: String, context: inout Context) -> [Attr] {
        var result: [Attr] = []
        guard let attributes = element.getAttributes() else { return result }
        for attribute in attributes.asList() {
            let name = attribute.getKey().lowercased()
            let value = attribute.getValue()
            switch (name, tag) {
            case ("data-sourcepos", _):
                if blockTagsWithLine.contains(tag), let line = parseSourceLine(value) {
                    result.append(("data-line", String(line)))
                }
            case ("id", _), ("name", "a"):
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.count <= 256,
                      !trimmed.lowercased().hasPrefix(reservedIDPrefix) else { continue }
                if name == "id" {
                    guard !context.usedIDs.contains(trimmed) else { continue }
                    context.usedIDs.insert(trimmed)
                }
                result.append((name, trimmed))
            case ("title", _), ("alt", "img"):
                result.append((name, String(value.prefix(1024))))
            case ("lang", _):
                if value.range(of: #"^[A-Za-z0-9-]{1,35}$"#, options: .regularExpression) != nil {
                    result.append((name, value))
                }
            case ("dir", _):
                if ["ltr", "rtl", "auto"].contains(value.lowercased()) { result.append((name, value.lowercased())) }
            case ("align", _):
                if ["left", "right", "center", "justify"].contains(value.lowercased()) {
                    result.append((name, value.lowercased()))
                }
            case ("valign", "td"), ("valign", "th"), ("valign", "tr"):
                if ["top", "middle", "bottom", "baseline"].contains(value.lowercased()) {
                    result.append((name, value.lowercased()))
                }
            case ("class", _):
                let classes = value.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter(isAllowedClass)
                if !classes.isEmpty { result.append((name, classes.joined(separator: " "))) }
            case ("href", "a"):
                if let url = sanitizeURL(value, for: .link) { result.append((name, url)) }
            case ("src", "img"):
                if let url = sanitizeURL(value, for: .image) { result.append((name, url)) }
            case ("width", "img"), ("height", "img"), ("width", "col"), ("width", "td"), ("width", "th"):
                if value.range(of: #"^\d{1,5}(%|px)?$"#, options: .regularExpression) != nil {
                    result.append((name, value))
                }
            case ("start", "ol"), ("value", "li"):
                if let n = Int(value.trimmingCharacters(in: .whitespaces)), abs(n) < 1_000_000_000 {
                    result.append((name, String(n)))
                }
            case ("type", "ol"):
                if ["1", "a", "A", "i", "I"].contains(value) { result.append((name, value)) }
            case ("reversed", "ol"), ("open", "details"):
                result.append((name, ""))
            case ("colspan", "td"), ("colspan", "th"), ("rowspan", "td"), ("rowspan", "th"), ("span", "col"), ("span", "colgroup"):
                if let n = Int(value.trimmingCharacters(in: .whitespaces)), n >= 0, n <= 1000 {
                    result.append((name, String(n)))
                }
            default:
                continue // Everything else (on*, style, srcset, ping, formaction, …) is dropped.
            }
        }
        return result
    }

    // MARK: Text, math and emoji

    /// Escapes a text node, expanding math placeholders and emoji shortcodes outside code.
    private static func renderText(_ raw: String, context: inout Context) -> String {
        guard let pre = context.preprocessed else {
            return escapeText(context.codeDepth == 0 ? Emoji.replaceShortcodes(in: raw) : raw)
        }
        var text = raw
        if text.contains(pre.continuationToken) {
            text = text.replacingOccurrences(of: "\n" + pre.continuationToken, with: "")
                .replacingOccurrences(of: pre.continuationToken, with: "")
        }
        let prefix = pre.mathTokenPrefix
        guard text.contains(prefix) else {
            return escapeText(context.codeDepth == 0 ? Emoji.replaceShortcodes(in: text) : text)
        }
        var out = ""
        var rest = Substring(text)
        while let range = rest.range(of: prefix) {
            let before = String(rest[..<range.lowerBound])
            out += escapeText(context.codeDepth == 0 ? Emoji.replaceShortcodes(in: before) : before)
            let afterPrefix = rest[range.upperBound...]
            let digits = afterPrefix.prefix(while: { $0.isASCII && $0.isNumber })
            let tail = afterPrefix.dropFirst(digits.count)
            if let index = Int(digits), tail.first == "z", pre.math.indices.contains(index) {
                let span = pre.math[index]
                if context.codeDepth > 0 {
                    // Raw HTML code element: show the original source.
                    out += escapeText(span.display ? "$$" + span.tex + "$$" : "$" + span.tex + "$")
                } else if let limit = context.eagerMathLimit, context.mathRendered >= limit {
                    out += mathPlaceholder(span.tex, display: span.display)
                } else {
                    context.mathRendered += 1
                    out += mathMarkup(span.tex, display: span.display)
                }
                rest = tail.dropFirst()
            } else {
                out += escapeText(prefix)
                rest = afterPrefix
            }
        }
        out += escapeText(context.codeDepth == 0 ? Emoji.replaceShortcodes(in: String(rest)) : String(rest))
        return out
    }

    /// Element text with math placeholders turned back into their TeX (for slugs and the outline).
    private static func plainText(of element: Element, context: Context) -> String {
        var text = (try? element.text()) ?? ""
        guard let pre = context.preprocessed, text.contains("mdr") else { return text }
        text = text.replacingOccurrences(of: pre.continuationToken, with: "")
        while let range = text.range(of: pre.mathTokenPrefix) {
            let digits = text[range.upperBound...].prefix(while: { $0.isASCII && $0.isNumber })
            let end = text.index(range.upperBound, offsetBy: digits.count)
            guard let index = Int(digits), end < text.endIndex, text[end] == "z", pre.math.indices.contains(index) else {
                text.replaceSubrange(range, with: "")
                continue
            }
            text.replaceSubrange(range.lowerBound...end, with: pre.math[index].tex)
        }
        return text
    }

    // MARK: Code blocks, math blocks and diagrams

    /// `<pre><code class="language-x">` → highlighted code, a math block or a diagram.
    /// Returns nil to fall back to ordinary sanitization.
    private static func renderCodeBlock(_ pre: Element, context: inout Context) -> String? {
        let meaningful = pre.getChildNodes().filter { node in
            if let text = node as? TextNode { return !text.isBlank() }
            return true
        }
        guard meaningful.count == 1, let code = meaningful.first as? Element, code.tagNameNormal() == "code",
              code.children().isEmpty() else { return nil }
        let classes = attr(code, "class").split(separator: " ")
        guard let languageClass = classes.first(where: { $0.hasPrefix("language-") }) else { return nil }
        let language = String(languageClass.dropFirst("language-".count)).lowercased()
        guard language.range(of: #"^[a-z0-9_+#.-]{1,64}$"#, options: .regularExpression) != nil else { return nil }
        let source = code.getChildNodes().compactMap { ($0 as? TextNode)?.getWholeText() }.joined()
        let line = sourceLine(of: pre).map { " data-line=\"\($0)\"" } ?? ""

        switch language {
        case "math":
            let tex = source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tex.isEmpty, tex.count <= MarkdownPreprocessor.maxTeXLength else { return nil }
            return "<div class=\"mdr-math-block\"\(line)><span class=\"mdr-math mdr-math-display\">"
                + ScriptEngine.shared.renderMath(tex, display: true) + "</span></div>"
        case "mermaid":
            return diagramMarkup(source, line: line, context: &context)
        default:
            guard let highlighted = ScriptEngine.shared.highlight(source, language: language) else { return nil }
            return "<pre\(line)><code class=\"language-\(escapeAttribute(language)) hljs\">" + highlighted + "</code></pre>"
        }
    }

    private static func diagramMarkup(_ source: String, line: String, context: inout Context) -> String {
        if let markup = diagramMarkup(for: source, line: line) { return markup }
        let code = "<code class=\"language-mermaid\">" + escapeText(source) + "</code>"
        guard DiagramCache.shared.isRenderingAvailable else { return "<pre\(line)>\(code)</pre>" }
        if context.pendingDiagrams.count < 100, !context.pendingDiagrams.contains(source) {
            context.pendingDiagrams.append(source)
        }
        return "<pre class=\"mdr-diagram-pending\"\(line) data-diagram-key=\"\(diagramKey(source))\">\(code)</pre>"
    }

    /// Rendered math, as the preview shows it.
    public static func mathMarkup(_ tex: String, display: Bool, output: String = "htmlAndMathml") -> String {
        "<span class=\"mdr-math\(display ? " mdr-math-display" : "")\">" + ScriptEngine.shared.renderMath(tex, display: display, output: output) + "</span>"
    }

    /// Math left for the preview to render as it nears the screen (see `RenderOptions.eagerMathLimit`).
    static func mathPlaceholder(_ tex: String, display: Bool) -> String {
        "<span class=\"mdr-math mdr-math-pending\(display ? " mdr-math-display" : "")\" data-tex=\"" + escapeAttribute(tex) + "\"></span>"
    }

    public static let mathPlaceholderPrefix = "<span class=\"mdr-math mdr-math-pending"

    /// The HTML with every math placeholder rendered: for export, print and anything else
    /// shown without the preview's bridge.
    ///
    /// Print and PDF ask KaTeX for HTML only on math the preview has not rendered yet. Math
    /// already in the page keeps its MathML: dropping it changes how WebKit paginates.
    public static func resolvingMath(in html: String, output: String = "htmlAndMathml") -> String {
        resolvingMathPlaceholders(in: html, output: output)
    }

    private static func resolvingMathPlaceholders(in html: String, output: String) -> String {
        guard html.contains(mathPlaceholderPrefix) else { return html }
        // Find the placeholders, render them on several threads, then put them in place.
        var pieces: [Substring] = []          // text between placeholders
        var math: [(tex: String, display: Bool)?] = []
        var rest = html[...]
        while let start = rest.range(of: mathPlaceholderPrefix),
              let end = rest.range(of: "></span>", range: start.upperBound..<rest.endIndex) {
            pieces.append(rest[..<start.lowerBound])
            let tag = rest[start.lowerBound..<end.lowerBound]
            if let texStart = tag.range(of: "data-tex=\"")?.upperBound, let texEnd = tag[texStart...].firstIndex(of: "\"") {
                math.append((unescapeAttribute(String(tag[texStart..<texEnd])), tag.contains("mdr-math-display")))
            } else {
                pieces[pieces.count - 1] += rest[start.lowerBound..<end.upperBound]
                math.append(nil)
            }
            rest = rest[end.upperBound...]
        }
        var rendered = [String](repeating: "", count: math.count)
        rendered.withUnsafeMutableBufferPointer { buffer in
            let out = buffer
            DispatchQueue.concurrentPerform(iterations: math.count) { i in
                if let m = math[i] { out[i] = mathMarkup(m.tex, display: m.display, output: output) }
            }
        }
        var result = ""
        result.reserveCapacity(html.utf8.count + html.utf8.count / 4)
        for i in 0..<math.count {
            result += pieces[i]
            result += rendered[i]
        }
        result += rest
        return result
    }

    /// Reverses `escapeAttribute`.
    static func unescapeAttribute(_ value: String) -> String {
        guard value.contains("&") else { return value }
        return value.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#96;", with: "`").replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// The finished markup for a diagram (rendered, or its error), or nil while it's still pending.
    /// `line` is the ` data-line="…"` attribute, or empty.
    public static func diagramMarkup(for source: String, line: String = "") -> String? {
        switch DiagramCache.shared.entry(for: source) {
        case .rendered(let light, let dark)?:
            return "<div class=\"mdr-diagram\"\(line)>"
                + "<img class=\"mdr-diagram-light\" alt=\"Diagram\" src=\"\(escapeAttribute(light))\">"
                + "<img class=\"mdr-diagram-dark\" alt=\"Diagram\" src=\"\(escapeAttribute(dark))\">"
                + "</div>"
        case .failed(let message)?:
            let code = "<code class=\"language-mermaid\">" + escapeText(source) + "</code>"
            return "<div class=\"mdr-diagram-error\"\(line)><p>Diagram error: \(escapeText(String(message.prefix(500))))</p><pre>\(code)</pre></div>"
        case nil:
            return nil
        }
    }

    /// The HTML with each finished diagram in place of its pending placeholder, as the preview
    /// shows it once the diagrams are drawn: for exporting and printing. Diagrams that aren't
    /// finished keep their placeholder (their source as code).
    public static func resolvingDiagrams(in html: String, sources: [String]) -> String {
        var markup: [String: String] = [:]
        for source in sources {
            if let finished = diagramMarkup(for: source) { markup[diagramKey(source)] = finished }
        }
        guard !markup.isEmpty else { return html }
        let open = "<pre class=\"mdr-diagram-pending\""
        var out = ""
        out.reserveCapacity(html.utf8.count)
        var rest = html[...]
        while let start = rest.range(of: open), let end = rest.range(of: "</pre>", range: start.upperBound..<rest.endIndex) {
            out += rest[..<start.lowerBound]
            let placeholder = rest[start.lowerBound..<end.upperBound]
            if let keyStart = placeholder.range(of: "data-diagram-key=\"")?.upperBound,
               let keyEnd = placeholder[keyStart...].firstIndex(of: "\""),
               let finished = markup[String(placeholder[keyStart..<keyEnd])] {
                out += finished
            } else {
                out += placeholder
            }
            rest = rest[end.upperBound...]
        }
        out += rest
        return out
    }

    /// Identifies a pending diagram's placeholder in the page (FNV-1a of its source), so the
    /// finished diagram can replace it in place instead of re-rendering the whole document.
    public static func diagramKey(_ source: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in source.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }

    // MARK: GitHub alerts

    public static let alertTypes: Set<String> = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]

    /// `> [!NOTE]` on its own first line turns a blockquote into a GitHub alert.
    private static func alertType(of blockquote: Element, context: inout Context) -> String? {
        guard let paragraph = blockquote.children().array().first, paragraph.tagNameNormal() == "p",
              let first = paragraph.getChildNodes().first as? TextNode else { return nil }
        let text = first.getWholeText()
        guard text.hasPrefix("[!"), let close = text.firstIndex(of: "]") else { return nil }
        let type = text[text.index(text.startIndex, offsetBy: 2)..<close].uppercased()
        guard alertTypes.contains(type) else { return nil }
        let after = text[text.index(after: close)...]
        let restOfLine = after.prefix(while: { $0 != "\n" })
        guard restOfLine.allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }
        let remainder = String(after.dropFirst(restOfLine.count).drop(while: { $0 == "\n" }))
        let otherContent = paragraph.getChildNodes().dropFirst().contains { node in
            if let text = node as? TextNode { return !text.isBlank() }
            if let element = node as? Element { return element.tagNameNormal() != "br" }
            return false
        }
        if remainder.isEmpty && !otherContent {
            context.skipped.insert(ObjectIdentifier(paragraph))
        } else {
            context.textOverrides[ObjectIdentifier(first)] = remainder
            // A hard line break right after the marker would leave an empty first line.
            if remainder.isEmpty, let br = paragraph.getChildNodes().dropFirst().first(where: { !(($0 as? TextNode)?.isBlank() ?? false) }) as? Element,
               br.tagNameNormal() == "br" {
                context.skipped.insert(ObjectIdentifier(br))
            }
        }
        return type
    }

    private static func isAllowedClass(_ name: String) -> Bool {
        if ["footnotes", "footnote-ref", "footnote-backref", "data-footnote-backref"].contains(name) { return true }
        return name.range(of: #"^language-[A-Za-z0-9_+#.-]{1,64}$"#, options: .regularExpression) != nil
    }

    private static func addClass(_ cls: String, to attributes: inout [Attr]) {
        if let index = attributes.firstIndex(where: { $0.name == "class" }) {
            attributes[index].value += " " + cls
        } else {
            attributes.append(("class", cls))
        }
    }

    // MARK: Video

    public static let videoExtensions = MediaTypes.video

    /// A sanitized http(s) URL whose path ends in a video extension, or nil.
    public static func remoteVideoURL(_ raw: String) -> String? {
        guard let url = sanitizeURL(raw, for: .link), let scheme = scheme(of: url),
              scheme == "http" || scheme == "https",
              let parsed = URL(string: url) ?? URL(string: url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? ""),
              videoExtensions.contains(parsed.pathExtension.lowercased()) else { return nil }
        return url
    }

    /// GitHub renders a paragraph that is nothing but a video URL as a player.
    private static func bareVideoLink(in paragraph: Element) -> String? {
        let meaningful = paragraph.getChildNodes().filter { node in
            if let text = node as? TextNode { return !text.isBlank() }
            return true
        }
        guard meaningful.count == 1, let link = meaningful.first as? Element, link.tagNameNormal() == "a" else { return nil }
        let href = attr(link, "href")
        guard let url = remoteVideoURL(href),
              (try? link.text())?.trimmingCharacters(in: .whitespaces) == href else { return nil }
        return url
    }

    /// A relative path (resolved next to the document) ending in a video extension, or nil.
    public static func localVideoURL(_ raw: String) -> String? {
        guard let url = sanitizeURL(raw, for: .image), scheme(of: url) == nil,
              !url.hasPrefix("#"), !url.hasPrefix("?"), !url.hasPrefix("//"),
              let path = url.split(separator: "?", maxSplits: 1).first?.split(separator: "#", maxSplits: 1).first,
              videoExtensions.contains((String(path) as NSString).pathExtension.lowercased()) else { return nil }
        return url
    }

    /// The only video markup the preview ever contains: click-to-play, no autoplay,
    /// no poster. Remote (http/https) sources only load if the page's CSP allows
    /// it; local ones are served by the preview's scheme handler.
    public static func videoMarkup(_ url: String, local: Bool = false, loop: Bool = false, muted: Bool = false) -> String {
        let src = escapeAttribute(url)
        var html = "<span class=\"mdr-video\(local ? " mdr-video-local" : "")\"><video src=\"\(src)\" controls preload=\"metadata\" playsinline"
        if loop { html += " loop" }
        if muted { html += " muted" }
        if local {
            return html + "></video><span class=\"mdr-video-caption\"><a href=\"\(src)\">\(escapeText(url))</a></span></span>"
        }
        html += "></video><span class=\"mdr-video-caption\"><span class=\"mdr-video-note\">Remote video is off. "
        html += "Turn on View ▸ Load Remote Images &amp; Video to play it here.</span> "
        html += "<a href=\"\(src)\" rel=\"noopener noreferrer nofollow\">\(escapeText(url))</a></span></span>"
        return html
    }

    // MARK: URLs

    public enum URLKind { case link, image }

    /// Returns a safe version of `raw` or nil if the URL must not be emitted.
    /// Mirrors browser URL pre-processing so that what we check is what the
    /// browser would actually resolve.
    public static func sanitizeURL(_ raw: String, for kind: URLKind) -> String? {
        // Browsers strip leading/trailing C0 controls + space, and remove tab/LF/CR anywhere.
        var scalars = Array(raw.unicodeScalars)
        while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
        while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
        scalars.removeAll { $0 == "\t" || $0 == "\n" || $0 == "\r" }
        // Any remaining control character is suspicious; refuse the URL outright.
        if scalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return nil }
        var url = String(String.UnicodeScalarView(scalars))
        guard !url.isEmpty, url.utf8.count <= 64 * 1024 else { return nil }

        // Protocol-relative (`//host`, `\\host`, `/\host`): pin it to https so it can
        // never be interpreted relative to the preview's internal scheme.
        let lead = url.prefix(2)
        if lead.count == 2, lead.allSatisfy({ $0 == "/" || $0 == "\\" }) {
            url = "https://" + url.drop(while: { $0 == "/" || $0 == "\\" })
        }

        guard let scheme = scheme(of: url) else {
            return url // Relative reference (path, query or fragment).
        }
        switch kind {
        case .link:
            return ["http", "https", "mailto"].contains(scheme) ? url : nil
        case .image:
            if scheme == "http" || scheme == "https" { return url }
            if scheme == "data" {
                let pattern = #"^data:image/(png|gif|jpe?g|webp|bmp|avif|x-icon);base64,[A-Za-z0-9+/=\s]*$"#
                return url.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil ? url : nil
            }
            return nil
        }
    }

    /// The URL scheme per the WHATWG URL spec (`ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"`).
    public static func scheme(of url: String) -> String? {
        guard let colon = url.firstIndex(of: ":") else { return nil }
        let candidate = url[url.startIndex..<colon]
        guard let first = candidate.first, first.isASCII, first.isLetter else { return nil }
        guard candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
            return nil
        }
        return candidate.lowercased()
    }

    // MARK: Helpers

    private static func attr(_ element: Element, _ name: String) -> String {
        (try? element.attr(name)) ?? ""
    }

    private static func sourceLine(of element: Element) -> Int? {
        guard element.hasAttr("data-sourcepos") else { return nil }
        return parseSourceLine(attr(element, "data-sourcepos"))
    }

    /// `data-sourcepos="12:1-14:7"` → 12
    private static func parseSourceLine(_ value: String) -> Int? {
        guard let colon = value.firstIndex(of: ":") else { return nil }
        guard let line = Int(value[value.startIndex..<colon]), line > 0 else { return nil }
        return line
    }

    private static func firstMeaningfulChild(of element: Element) -> Node? {
        element.getChildNodes().first { node in
            if let text = node as? TextNode { return !text.isBlank() }
            return node is Element
        }
    }

    private static func isCheckboxInput(_ node: Node) -> Bool {
        guard let element = node as? Element, element.tagNameNormal() == "input" else { return false }
        return attr(element, "type").lowercased() == "checkbox"
    }

    /// GitHub-style heading anchor slug.
    public static func slugify(_ text: String) -> String {
        var slug = ""
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                slug.unicodeScalars.append(scalar)
            } else if scalar == " " {
                slug += "-"
            }
        }
        return String(slug.prefix(200))
    }

    private static func uniqueID(_ base: String, context: inout Context) -> String {
        guard !base.isEmpty, !base.hasPrefix(reservedIDPrefix) else { return "" }
        var candidate = base
        var counter = 1
        while context.usedIDs.contains(candidate) {
            candidate = "\(base)-\(counter)"
            counter += 1
        }
        context.usedIDs.insert(candidate)
        return candidate
    }

    public static func escapeText(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for ch in text.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\0": out += "\u{FFFD}"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    public static func escapeAttribute(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for ch in text.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            case "`": out += "&#96;"
            case "\0": out += "\u{FFFD}"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}
