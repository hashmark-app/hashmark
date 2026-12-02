import Foundation
import JavaScriptCore
import SwiftSoup

/// Runs highlight.js and KaTeX in a private JavaScriptCore context, outside the
/// web view, while the document is rendered. Math is KaTeX's HTML layout (with KaTeX's
/// stylesheet and fonts, `KaTeXAssets`), plus its MathML for VoiceOver.
///
/// The context has no DOM, no network and no access to the app: it only turns
/// strings into strings. Its output is still treated as untrusted and is
/// validated (code) or rebuilt from an allowlist (math) before use.
public final class ScriptEngine {
    public static let shared = ScriptEngine()

    public static let maxHighlightLength = 100_000

    private let lock = NSLock()
    private var context: JSContext?
    private var loadFailed = false
    private let highlightCache = NSCache<NSString, NSString>()
    private let mathCache = NSCache<NSString, NSString>()
    private var languages: Set<String> = []

    private init() {
        // Cost ≈ characters (code + highlighted HTML). A 10 MB document needs ~15 M, and when
        // they don't all fit, every re-render after an edit re-highlights everything (~6 s).
        // NSCache still gives the memory back under pressure.
        highlightCache.totalCostLimit = 32 * 1024 * 1024
        mathCache.countLimit = 4_000
    }

    /// Resource bundle: the app, or the Quick Look extension that embeds the same files.
    public static var resourceBundle: Bundle {
        Bundle(for: ScriptEngine.self)
    }

    /// A bundled script and its URL. highlight.js and KaTeX ship LZFSE-compressed (a build step
    /// writes `name.lzfse`; decompressing takes a few ms, on the thread that loads them).
    static func script(_ name: String) -> (String, URL)? {
        guard let url = resourceBundle.url(forResource: name, withExtension: "lzfse"),
              let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data,
              let source = String(data: data, encoding: .utf8) else { return nil }
        return (source, url)
    }

    private func loadedContext() -> JSContext? {
        if let context { return context }
        if loadFailed { return nil }
        guard let context = JSContext() else { loadFailed = true; return nil }
        context.name = "Hashmark.ScriptEngine"
        var failed = false
        context.exceptionHandler = { _, _ in failed = true }
        for name in ["highlight.min.js", "katex.min.js"] {
            guard let (source, url) = Self.script(name) else {
                loadFailed = true
                return nil
            }
            context.evaluateScript(source, withSourceURL: url)
        }
        guard !failed, context.objectForKeyedSubscript("hljs")?.isUndefined == false,
              context.objectForKeyedSubscript("katex")?.isUndefined == false else {
            loadFailed = true
            return nil
        }
        context.exceptionHandler = { context, exception in context?.exception = exception }
        if let list = context.evaluateScript("hljs.listLanguages().concat(hljs.listLanguages().flatMap(function(l){var d=hljs.getLanguage(l);return (d&&d.aliases)||[]}))")?.toArray() as? [String] {
            languages = Set(list.map { $0.lowercased() })
        }
        self.context = context
        return context
    }

    // MARK: Code

    /// Syntax-highlighted HTML for `code`, containing only `<span class="hljs-…">`
    /// and escaped text, or nil (unknown language, too large, or invalid output).
    public func highlight(_ code: String, language: String) -> String? {
        let language = language.lowercased()
        guard !code.isEmpty, code.utf16.count <= Self.maxHighlightLength,
              language.range(of: #"^[a-z0-9_+#.-]{1,40}$"#, options: .regularExpression) != nil else { return nil }
        let key = "\(language)\u{0}\(code)" as NSString
        lock.lock()
        defer { lock.unlock() }
        if let cached = highlightCache.object(forKey: key) { return cached.length == 0 ? nil : cached as String }
        guard let context = loadedContext(), languages.contains(language),
              let hljs = context.objectForKeyedSubscript("hljs"),
              let options = JSValue(object: ["language": language, "ignoreIllegals": true], in: context),
              let value = hljs.invokeMethod("highlight", withArguments: [code, options])?.objectForKeyedSubscript("value"),
              value.isString, let html = value.toString() else {
            highlightCache.setObject("", forKey: key, cost: 1)
            return nil
        }
        let validated = Self.validateHighlightHTML(html)
        highlightCache.setObject((validated ?? "") as NSString, forKey: key, cost: (validated?.utf16.count ?? 0) + key.length)
        return validated
    }

    /// Loads highlight.js and KaTeX on a background thread (rendering waits on the lock if it's still loading).
    /// Loads the engines in the background if `text` will need them (a code fence or a `$`),
    /// called as a document opens, so they're ready by the time it renders and documents
    /// without code or math never load them (7.4 MB; see docs/benchmarks.md).
    public func prewarmInBackground(ifNeededFor text: String) {
        let thread = Thread { [self] in
            let ns = text as NSString
            let needed = ns.range(of: "```").location != NSNotFound || ns.range(of: "~~~").location != NSNotFound
                || ns.range(of: "$").location != NSNotFound
            guard needed else { return }
            lock.lock()
            _ = loadedContext()
            lock.unlock()
            _ = renderMath("x", display: false)
        }
        thread.stackSize = MarkdownRenderer.renderStackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    public func prewarmInBackground() {
        let thread = Thread { [self] in
            lock.lock()
            _ = loadedContext()
            lock.unlock()
            _ = renderMath("x", display: false)
            _ = Emoji.table.count
        }
        thread.stackSize = MarkdownRenderer.renderStackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    public func supportsLanguage(_ language: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        _ = loadedContext()
        return languages.contains(language.lowercased())
    }

    /// Accepts only the exact shapes highlight.js produces — balanced
    /// `<span class="hljs-…">…</span>` (or `language-…` for embedded languages)
    /// and entity-escaped text — and re-emits them.
    /// Anything else rejects the whole block (it then renders unhighlighted).
    public static func validateHighlightHTML(_ html: String) -> String? {
        var out = ""
        out.reserveCapacity(html.utf8.count)
        var depth = 0
        var rest = Substring(html)
        while !rest.isEmpty {
            if rest.hasPrefix("</span>") {
                guard depth > 0 else { return nil }
                depth -= 1
                out += "</span>"
                rest = rest.dropFirst(7)
            } else if rest.hasPrefix("<span class=\"") {
                let afterPrefix = rest.dropFirst(13)
                guard let quote = afterPrefix.firstIndex(of: "\""),
                      afterPrefix[afterPrefix.index(after: quote)...].hasPrefix(">") else { return nil }
                let classes = afterPrefix[..<quote].split(separator: " ")
                guard !classes.isEmpty, classes.count <= 4, classes.allSatisfy({ cls in
                    cls.count <= 40 && cls.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
                }), classes.first!.hasPrefix("hljs-") || classes.first!.hasPrefix("language-") else { return nil }
                out += "<span class=\"" + classes.joined(separator: " ") + "\">"
                depth += 1
                guard depth <= 64 else { return nil }
                rest = afterPrefix[afterPrefix.index(after: quote)...].dropFirst()
            } else if rest.hasPrefix("<") || rest.hasPrefix(">") {
                return nil
            } else if rest.hasPrefix("&") {
                let entities = ["&amp;", "&lt;", "&gt;", "&quot;", "&#x27;", "&#39;"]
                guard let entity = entities.first(where: { rest.hasPrefix($0) }) else { return nil }
                out += entity
                rest = rest.dropFirst(entity.count)
            } else {
                let end = rest.firstIndex(where: { $0 == "<" || $0 == ">" || $0 == "&" || $0 == "\0" }) ?? rest.endIndex
                if end == rest.startIndex { return nil } // NUL
                out += rest[..<end]
                rest = rest[end...]
            }
        }
        return depth == 0 ? out : nil
    }

    // MARK: Math

    /// Sanitized KaTeX HTML for `tex` (with its MathML, for VoiceOver), or an escaped error marker. Safe on any thread: when the
    /// shared context is busy (another render, or other parts of an export), the math renders
    /// in one of a few extra KaTeX-only contexts instead of waiting.
    ///
    /// `output` is `html` for print and PDF export. Those pages are painted, not read by
    /// VoiceOver, and KaTeX's HTML-only output is about half the markup of `htmlAndMathml`.
    public func renderMath(_ tex: String, display: Bool, output: String = "htmlAndMathml") -> String {
        let key = "\(output == "html" ? "H" : "")\(display ? "D" : "I")\u{0}\(tex)" as NSString
        if let cached = mathCache.object(forKey: key) { return cached as String } // NSCache is thread-safe
        let html: String
        if lock.try() {
            html = Self.renderMath(tex, display: display, output: output, in: loadedContext())
            lock.unlock()
        } else if let extra = takeMathContext() {
            html = Self.renderMath(tex, display: display, output: output, in: extra)
            returnMathContext(extra)
        } else {
            lock.lock()
            html = Self.renderMath(tex, display: display, output: output, in: loadedContext())
            lock.unlock()
        }
        mathCache.setObject(html as NSString, forKey: key)
        return html
    }

    // Extra KaTeX-only contexts (each has its own JavaScript VM, so they run in parallel).
    private let mathPoolLock = NSLock()
    private var idleMathContexts: [JSContext] = []
    private var mathContextCount = 0
    private static let maxExtraMathContexts = max(0, min(3, ProcessInfo.processInfo.activeProcessorCount / 2 - 1))

    private func takeMathContext() -> JSContext? {
        mathPoolLock.lock()
        if let context = idleMathContexts.popLast() { mathPoolLock.unlock(); return context }
        guard mathContextCount < Self.maxExtraMathContexts else { mathPoolLock.unlock(); return nil }
        mathContextCount += 1
        mathPoolLock.unlock()
        guard let context = JSContext(), let (source, url) = Self.script("katex.min.js") else { return nil }
        context.name = "Hashmark.ScriptEngine.math"
        context.evaluateScript(source, withSourceURL: url)
        guard context.objectForKeyedSubscript("katex")?.isUndefined == false else { return nil }
        context.exceptionHandler = { context, exception in context?.exception = exception }
        return context
    }

    private func returnMathContext(_ context: JSContext) {
        mathPoolLock.lock()
        idleMathContexts.append(context)
        mathPoolLock.unlock()
    }

    private static func renderMath(_ tex: String, display: Bool, output: String, in context: JSContext?) -> String {
        var html = mathError(tex, display: display, message: "Math could not be rendered")
        if let context, let katex = context.objectForKeyedSubscript("katex"),
           let options = JSValue(object: [
               "displayMode": display,
               "output": output,
               "throwOnError": true,
               "trust": false,
               "strict": "ignore",
               "maxSize": 50,
               "maxExpand": 500,
           ], in: context) {
            context.exception = nil
            let value = katex.invokeMethod("renderToString", withArguments: [tex, options])
            if let exception = context.exception {
                context.exception = nil
                let message = exception.objectForKeyedSubscript("message")?.toString() ?? "Invalid math"
                html = mathError(tex, display: display, message: message)
            } else if let value, value.isString, let raw = value.toString(),
                      let katex = KaTeXHTMLSanitizer.sanitize(raw, display: display) {
                html = katex
            }
        }
        return html
    }

    public static func mathError(_ tex: String, display: Bool, message: String) -> String {
        let source = display ? "$$" + tex + "$$" : "$" + tex + "$"
        return "<code class=\"mdr-math-error\" title=\"\(HTMLSanitizer.escapeAttribute(String(message.prefix(300))))\">"
            + HTMLSanitizer.escapeText(source) + "</code>"
    }
}

/// Rebuilds KaTeX's MathML output from a strict allowlist.
public enum MathMLSanitizer {
    public static let allowedTags: Set<String> = [
        "math", "semantics", "mrow", "mi", "mn", "mo", "ms", "mtext", "mspace", "msub", "msup",
        "msubsup", "munder", "mover", "munderover", "mfrac", "msqrt", "mroot", "mstyle", "mpadded",
        "mphantom", "menclose", "mtable", "mtr", "mtd", "mlabeledtr", "mmultiscripts", "mprescripts",
        "none", "merror",
    ]
    public static let droppedWithContent: Set<String> = ["annotation", "annotation-xml", "maction", "script", "style"]
    public static let allowedAttributes: Set<String> = [
        "display", "mathvariant", "displaystyle", "scriptlevel", "stretchy", "fence", "separator",
        "lspace", "rspace", "minsize", "maxsize", "movablelimits", "accent", "accentunder", "largeop",
        "symmetric", "columnalign", "rowalign", "columnspacing", "rowspacing", "columnlines", "rowlines",
        "frame", "framespacing", "equalrows", "equalcolumns", "width", "height", "depth", "voffset",
        "linethickness", "notation", "mathcolor", "mathbackground", "side", "align", "form",
        "columnspan", "rowspan", "linebreak",
    ]

    public static func sanitize(_ katexHTML: String, display: Bool) -> String? {
        guard let document = try? SwiftSoup.parse(katexHTML, "", Parser.xmlParser()),
              let math = try? document.getElementsByTag("math").first() else { return nil }
        var out = ""
        enum Work { case node(Node, Int), close(String) }
        var stack: [Work] = [.node(math, 0)]
        while let work = stack.popLast() {
            switch work {
            case .close(let tag):
                out += tag
            case .node(let node, let depth):
                if let text = node as? TextNode {
                    out += HTMLSanitizer.escapeText(text.getWholeText())
                    continue
                }
                guard let element = node as? Element, depth < 100 else { continue }
                let tag = element.tagName().lowercased()
                if droppedWithContent.contains(tag) { continue }
                guard allowedTags.contains(tag) else {
                    for child in element.getChildNodes().reversed() { stack.append(.node(child, depth + 1)) }
                    continue
                }
                out += "<" + tag
                if tag == "math" {
                    out += " xmlns=\"http://www.w3.org/1998/Math/MathML\""
                    if display { out += " display=\"block\"" }
                }
                for attribute in element.getAttributes()?.asList() ?? [] {
                    let name = attribute.getKey().lowercased()
                    let value = attribute.getValue()
                    guard allowedAttributes.contains(name), !(tag == "math" && name == "display"),
                          value.count <= 100,
                          value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || " .%#+-".contains($0)) }) else { continue }
                    out += " " + name + "=\"" + HTMLSanitizer.escapeAttribute(value) + "\""
                }
                out += ">"
                stack.append(.close("</" + tag + ">"))
                for child in element.getChildNodes().reversed() { stack.append(.node(child, depth + 1)) }
            }
        }
        return out
    }
}
