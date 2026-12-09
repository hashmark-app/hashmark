import AppKit
import SwiftSoup

public enum RichTextExport {

    public struct Output {
        public let html: String
        public let rtfData: Data
        public let plainText: String
    }

    // MARK: - Public API

    /// All three flavours. Call on the main thread: the RTF step uses `NSAttributedString(html:)`.
    public static func export(markdown: String) -> Output {
        output(markdown: markdown, html: html(markdown: markdown))
    }

    /// The styled HTML fragment. Safe off the main thread (cmark and SwiftSoup only).
    public static func html(markdown: String) -> String {
        let options = RenderOptions(showFrontMatter: false, eagerMathLimit: 0)
        return postProcess(MarkdownRenderer.renderSafely(markdown, options: options).html)
    }

    /// Adds the RTF flavour to HTML from `html(markdown:)`. Main thread only: AppKit's HTML
    /// import runs WebKit. The HTML is sanitized, styled inline and has its remote images
    /// stripped first, so the conversion has nothing remote to load.
    public static func output(markdown: String, html: String) -> Output {
        dispatchPrecondition(condition: .onQueue(.main))
        return Output(html: html, rtfData: makeRTF(from: html), plainText: markdown)
    }

    public static func pasteboardItem(from output: Output) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(output.html, forType: .html)
        item.setData(output.rtfData, forType: .rtf)
        item.setString(output.plainText, forType: .string)
        return item
    }

    // MARK: - HTML Post-Processing

    static func postProcess(_ html: String) -> String {
        guard let doc = try? SwiftSoup.parseBodyFragment(html), let body = doc.body() else { return html }
        walk(body)
        return (try? body.html()) ?? html
    }

    private static func walk(_ element: Element) {
        for attr in ["data-sourcepos", "class", "id", "data-line", "data-diagram-key"] {
            try? element.removeAttr(attr)
        }

        if let existing = try? element.attr("style"), existing.contains("border-radius") {
            let cleaned = existing.replacingOccurrences(
                of: #"border-radius\s*:[^;]*;?"#, with: "", options: .regularExpression
            ).trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty {
                try? element.removeAttr("style")
            } else {
                try? element.attr("style", cleaned)
            }
        }

        let tag = element.tagNameNormal()

        switch tag {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            applyStyle(element, Styles.heading(tag))
        case "pre":
            applyStyle(element, Styles.pre)
            if let code = try? element.select("code").first() {
                applyStyle(code, Styles.code)
                try? code.removeAttr("class")
            }
        case "code":
            if element.parent()?.tagNameNormal() != "pre" {
                applyStyle(element, Styles.inlineCode)
            }
        case "table":
            applyStyle(element, Styles.table)
        case "th":
            applyStyle(element, Styles.th)
        case "td":
            applyStyle(element, Styles.td)
        case "blockquote":
            applyStyle(element, Styles.blockquote)
        case "a":
            let href = (try? element.attr("href")) ?? ""
            if let safe = HTMLSanitizer.sanitizeURL(href, for: .link) {
                try? element.attr("href", safe)
            }
        case "img":
            handleImage(element)
        case "input":
            if (try? element.attr("type")) == "checkbox" {
                let checked = element.hasAttr("checked")
                let text = checked ? "☑ " : "☐ "
                try? element.replaceWith(TextNode(text, ""))
                return
            }
        case "span":
            if let tex = try? element.attr("data-tex"), !tex.isEmpty {
                let code = try? Element(Tag.valueOf("code"), "")
                _ = try? code?.text(tex)
                if let code {
                    applyStyle(code, Styles.inlineCode)
                    try? element.replaceWith(code)
                }
                return
            }
        case "div":
            if element.children().size() == 1,
               let span = element.children().first(), span.tagNameNormal() == "span",
               let tex = try? span.attr("data-tex"), !tex.isEmpty {
                let pre = try? Element(Tag.valueOf("pre"), "")
                let code = try? Element(Tag.valueOf("code"), "")
                _ = try? code?.text(tex)
                if let pre, let code {
                    applyStyle(pre, Styles.pre)
                    applyStyle(code, Styles.code)
                    _ = try? pre.appendChild(code)
                    _ = try? element.replaceWith(pre)
                }
                return
            }
        default:
            break
        }

        for child in element.children().array() {
            walk(child)
        }
    }

    private static func handleImage(_ element: Element) {
        let src = (try? element.attr("src")) ?? ""
        if src.hasPrefix("http://") || src.hasPrefix("https://") {
            return
        }
        if src.hasPrefix("data:") {
            return
        }
        let alt = (try? element.attr("alt")) ?? ""
        if !alt.isEmpty {
            try? element.replaceWith(TextNode(alt, ""))
        } else {
            try? element.remove()
        }
    }

    private static func applyStyle(_ element: Element, _ style: String) {
        let existing = (try? element.attr("style")) ?? ""
        let merged = existing.isEmpty ? style : existing + "; " + style
        _ = try? element.attr("style", merged)
    }

    // MARK: - Inline Styles

    private enum Styles {
        static func heading(_ tag: String) -> String {
            let sizes: [String: String] = [
                "h1": "24px", "h2": "20px", "h3": "18px",
                "h4": "16px", "h5": "14px", "h6": "13px"
            ]
            let size = sizes[tag] ?? "16px"
            return "font-family: -apple-system, BlinkMacSystemFont, 'Helvetica Neue', Helvetica, Arial, sans-serif; font-size: \(size); font-weight: bold; margin-top: 1em; margin-bottom: 0.5em"
        }

        static let pre = "background-color: #f6f8fa; padding: 12px; overflow: auto; font-size: 13px; line-height: 1.45"
        static let code = "font-family: 'SF Mono', SFMono-Regular, Menlo, Consolas, 'Liberation Mono', monospace; font-size: 13px"
        static let inlineCode = "font-family: 'SF Mono', SFMono-Regular, Menlo, Consolas, 'Liberation Mono', monospace; font-size: 85%; background-color: #f0f0f0; padding: 0.2em 0.4em"
        static let table = "border-collapse: collapse; border-spacing: 0"
        static let th = "border: 1px solid #d0d7de; padding: 6px 13px; font-weight: bold"
        static let td = "border: 1px solid #d0d7de; padding: 6px 13px"
        static let blockquote = "border-left: 4px solid #d0d7de; margin: 0; padding: 0 1em; color: #57606a"
    }

    // MARK: - RTF Generation

    static func makeRTF(from html: String) -> Data {
        let safeHTML = stripRemoteImages(html)
        guard let attributed = NSAttributedString(
            html: Data(safeHTML.utf8),
            options: [
                .documentType: NSAttributedString.DocumentType.html,
                .characterEncoding: String.Encoding.utf8.rawValue,
            ],
            documentAttributes: nil
        ) else {
            return Data()
        }
        return (try? attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )) ?? Data()
    }

    private static func stripRemoteImages(_ html: String) -> String {
        guard let doc = try? SwiftSoup.parseBodyFragment(html), let body = doc.body() else { return html }
        for img in (try? body.select("img")) ?? Elements() {
            let src = (try? img.attr("src")) ?? ""
            if src.hasPrefix("http://") || src.hasPrefix("https://") {
                let alt = (try? img.attr("alt")) ?? ""
                if !alt.isEmpty {
                    try? img.replaceWith(TextNode(alt, ""))
                } else {
                    try? img.remove()
                }
            }
        }
        return (try? body.html()) ?? html
    }
}
