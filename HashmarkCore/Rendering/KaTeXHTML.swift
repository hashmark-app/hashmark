import Foundation
import SwiftSoup

/// KaTeX's stylesheet and fonts, for math as KaTeX lays it out (HTML output), in the preview,
/// exported HTML, print and Quick Look.
///
/// The stylesheet ships LZFSE-compressed; the fonts are woff2 as they are (already compressed).
/// Pages get the stylesheet with its fonts pointed at where that page can load them: the
/// preview's own scheme, or `data:` URLs in standalone pages (exported HTML, Quick Look).
public enum KaTeXAssets {
    /// The fonts KaTeX's stylesheet names (`KaTeX_Main-Regular`…), all shipped.
    public static let fontNames: [String] = [
        "KaTeX_AMS-Regular", "KaTeX_Caligraphic-Bold", "KaTeX_Caligraphic-Regular", "KaTeX_Fraktur-Bold",
        "KaTeX_Fraktur-Regular", "KaTeX_Main-Bold", "KaTeX_Main-BoldItalic", "KaTeX_Main-Italic", "KaTeX_Main-Regular",
        "KaTeX_Math-BoldItalic", "KaTeX_Math-Italic", "KaTeX_SansSerif-Bold", "KaTeX_SansSerif-Italic",
        "KaTeX_SansSerif-Regular", "KaTeX_Script-Regular", "KaTeX_Size1-Regular", "KaTeX_Size2-Regular",
        "KaTeX_Size3-Regular", "KaTeX_Size4-Regular", "KaTeX_Typewriter-Regular",
    ]

    /// A font's woff2 data, or nil for anything that isn't one of KaTeX's fonts.
    public static func font(named name: String) -> Data? {
        guard fontNames.contains(name),
              let url = ScriptEngine.resourceBundle.url(forResource: name, withExtension: "woff2") else { return nil }
        return try? Data(contentsOf: url)
    }

    /// KaTeX's stylesheet as shipped (fonts referenced as `fonts/<name>.woff2|woff|ttf`).
    private static let shippedStylesheet: String = {
        guard let url = ScriptEngine.resourceBundle.url(forResource: "katex.min.css", withExtension: "lzfse"),
              let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }()

    /// The stylesheet with each font's sources replaced by one woff2 URL from `url(name)`.
    public static func stylesheet(fontURL url: (String) -> String) -> String {
        let css = shippedStylesheet
        guard let pattern = try? NSRegularExpression(pattern: #"src:url\(fonts/(KaTeX_[A-Za-z0-9-]+)\.woff2\)[^;}]*"#) else { return css }
        var result = ""
        var last = css.startIndex
        for match in pattern.matches(in: css, range: NSRange(css.startIndex..., in: css)) {
            guard let whole = Range(match.range, in: css), let nameRange = Range(match.range(at: 1), in: css) else { continue }
            result += css[last..<whole.lowerBound]
            result += "src:url(\(url(String(css[nameRange])))) format(\"woff2\")"
            last = whole.upperBound
        }
        result += css[last...]
        return result
    }

    /// For the preview (and print): fonts from the preview's scheme, at /.mdr-katex/<name>.woff2.
    public static let fontPath = "/.mdr-katex/"
    public static let previewStylesheet: String = stylesheet { "\(PreviewTemplate.scheme)://\(PreviewTemplate.host)\(fontPath)\($0).woff2" }

    /// For standalone pages: the fonts inside the stylesheet as `data:` URLs (~350 KB).
    public static let embeddedStylesheet: String = stylesheet { name in
        "data:font/woff2;base64," + (font(named: name)?.base64EncodedString() ?? "")
    }
}

/// Rebuilds KaTeX's HTML output (with its MathML, for VoiceOver) from an allowlist, as the
/// MathML is: the TeX comes from the document, so the output is treated as untrusted.
///
/// Kept: `span` with KaTeX's classes and inline geometry and color (numbers with units,
/// keywords, colors; never `url(` or any other function but `rgb()`/`rgba()`), and the SVG KaTeX
/// draws (`svg`, `path`, `line`, numbers only). Classes that would switch on the preview's own
/// behavior (`mdr-`, `markdown-`, `hljs-`) are dropped. The `<math>` part goes through
/// `MathMLSanitizer`. Anything else is dropped, keeping its text.
public enum KaTeXHTMLSanitizer {
    static let styleProperties: Set<String> = [
        "background-color", "border-bottom-width", "border-color", "border-right-style", "border-right-width",
        "border-style", "border-top-width", "border-width", "bottom", "color", "height", "left", "margin",
        "margin-left", "margin-right", "margin-top", "min-width", "padding-left", "position", "top",
        "vertical-align", "width",
    ]
    static let svgAttributes: [String: Set<String>] = [
        "svg": ["width", "height", "viewBox", "preserveAspectRatio", "style"],
        "path": ["d"],
        "line": ["x1", "y1", "x2", "y2", "stroke-width"],
    ]

    public static func sanitize(_ katex: String, display: Bool) -> String? {
        guard let document = try? SwiftSoup.parse(katex, "", Parser.xmlParser()),
              let root = document.children().first() else { return nil }
        var out = ""
        enum Work { case node(Node, Int), close(String) }
        var stack: [Work] = [.node(root, 0)]
        while let work = stack.popLast() {
            switch work {
            case .close(let tag):
                out += tag
            case .node(let node, let depth):
                if let text = node as? TextNode {
                    out += HTMLSanitizer.escapeText(text.getWholeText())
                    continue
                }
                guard let element = node as? Element, depth < 200 else { continue }
                let tag = element.tagName()
                if ["script", "style", "title"].contains(tag.lowercased()) { continue } // nothing of these, text included
                if tag == "math" {
                    if let markup = try? element.outerHtml(), let math = MathMLSanitizer.sanitize(markup, display: display) { out += math }
                    continue
                }
                let attributes: String
                switch tag {
                case "span": attributes = spanAttributes(element)
                case "svg", "path", "line": attributes = svgAttributes(element, tag: tag)
                default:
                    // Not KaTeX's: keep the text inside, nothing else.
                    for child in element.getChildNodes().reversed() { stack.append(.node(child, depth + 1)) }
                    continue
                }
                if tag == "svg" { out += "<svg xmlns=\"http://www.w3.org/2000/svg\"" + attributes + ">" }
                else { out += "<" + tag + attributes + ">" }
                stack.append(.close("</" + tag + ">"))
                for child in element.getChildNodes().reversed() { stack.append(.node(child, depth + 1)) }
            }
        }
        return out
    }

    private static func spanAttributes(_ element: Element) -> String {
        var out = ""
        let classes = attribute(element, "class").split(separator: " ").filter { token in
            token.count <= 40 && token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
                && !token.hasPrefix("mdr") && !token.hasPrefix("markdown") && !token.hasPrefix("hljs")
        }
        if !classes.isEmpty { out += " class=\"" + classes.joined(separator: " ") + "\"" }
        if let style = cleanStyle(attribute(element, "style")) { out += " style=\"" + HTMLSanitizer.escapeAttribute(style) + "\"" }
        if attribute(element, "aria-hidden") == "true" { out += " aria-hidden=\"true\"" }
        return out
    }

    private static func svgAttributes(_ element: Element, tag: String) -> String {
        var out = ""
        for attribute in element.getAttributes()?.asList() ?? [] {
            let name = attribute.getKey(), value = attribute.getValue()
            guard svgAttributes[tag]?.contains(name) == true else { continue }
            switch name {
            case "style":
                if let style = cleanStyle(value) { out += " style=\"" + HTMLSanitizer.escapeAttribute(style) + "\"" }
            case "d":
                guard value.count <= 20_000, value.allSatisfy({ "MmLlHhVvCcSsQqTtAaZz0123456789 .,-e\n".contains($0) }) else { continue }
                out += " d=\"" + value + "\""
            case "preserveAspectRatio":
                guard value.count <= 40, value.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == " ") }) else { continue }
                out += " " + name + "=\"" + value + "\""
            default: // sizes and coordinates
                guard value.count <= 60, value.allSatisfy({ "0123456789 .,-%emxpt".contains($0) }) else { continue }
                out += " " + name + "=\"" + value + "\""
            }
        }
        return out
    }

    /// Properties whose values are keywords: only the ones KaTeX uses (never `fixed`, which
    /// could lay something over the whole preview).
    static let keywordValues: [String: Set<String>] = [
        "position": ["relative", "absolute"],
        "border-style": ["solid", "dashed", "dotted", "none"],
        "border-right-style": ["solid", "dashed", "dotted", "none"],
    ]

    /// The declarations of `style` with an allowed property and a plain value, or nil.
    static func cleanStyle(_ style: String) -> String? {
        var kept: [String] = []
        for declaration in style.split(separator: ";") {
            let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            let property = parts[0].lowercased()
            guard styleProperties.contains(property), isPlainValue(parts[1]) else { continue }
            if let keywords = keywordValues[property], !keywords.contains(parts[1].lowercased()) { continue }
            kept.append(property + ":" + parts[1])
        }
        return kept.isEmpty ? nil : kept.joined(separator: ";")
    }

    /// Lengths, numbers, keywords and colors: letters, digits, `# . , % -` and spaces, with
    /// parentheses only in `rgb(…)` / `rgba(…)`.
    static func isPlainValue(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 80,
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || " #.,%-()".contains($0)) }) else { return false }
        guard value.contains("(") || value.contains(")") else { return true }
        let lower = value.lowercased()
        return (lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(")) && lower.hasSuffix(")")
            && lower.filter { $0 == "(" }.count == 1 && lower.filter { $0 == ")" }.count == 1
    }

    private static func attribute(_ element: Element, _ name: String) -> String {
        (try? element.attr(name)) ?? ""
    }
}
