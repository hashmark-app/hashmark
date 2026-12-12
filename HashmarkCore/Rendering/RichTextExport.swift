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
    public static func export(markdown: String, baseDirectory: URL? = nil) -> Output {
        output(markdown: markdown, html: html(markdown: markdown, baseDirectory: baseDirectory))
    }

    /// The styled HTML fragment. Safe off the main thread (cmark and SwiftSoup only).
    ///
    /// `baseDirectory` is the document's folder. Local images under it are embedded as
    /// `data:` URIs when they can be read and the running total stays under 2 MB;
    /// otherwise the image becomes its alt text. Unreadable paths (sandbox) also fall
    /// back to alt text. Remote images stay as URLs in this HTML.
    public static func html(markdown: String, baseDirectory: URL? = nil) -> String {
        let options = RenderOptions(showFrontMatter: false, eagerMathLimit: 0)
        return postProcess(MarkdownRenderer.renderSafely(markdown, options: options).html, baseDirectory: baseDirectory)
    }

    /// Adds the RTF flavour to HTML from `html(markdown:)`. Main thread only: AppKit's HTML
    /// import runs WebKit.
    ///
    /// Remote images are stripped before that conversion, and the HTML is already
    /// sanitized with inline styles only (no `<style>`, no scripts, no external
    /// stylesheets), so the WebKit conversion loads nothing remote. A manual network
    /// check of that claim is still pending (spec 5.4).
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

    /// Running total of embedded local-image bytes. Shared across one `postProcess` walk.
    private struct ImageBudget {
        var remaining = 2 * 1024 * 1024
        let baseDirectory: URL?
    }

    static func postProcess(_ html: String, baseDirectory: URL? = nil) -> String {
        guard let doc = try? SwiftSoup.parseBodyFragment(html), let body = doc.body() else { return html }
        var budget = ImageBudget(baseDirectory: baseDirectory)
        walk(body, budget: &budget)
        return (try? body.html()) ?? html
    }

    private static func walk(_ element: Element, budget: inout ImageBudget) {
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
            handleImage(element, budget: &budget)
            return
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
            walk(child, budget: &budget)
        }
    }

    /// Remote URLs stay. `data:` URIs stay (count toward the 2 MB budget). A local
    /// path is embedded when the file is readable and the budget allows; otherwise
    /// the image becomes its alt text (or is dropped when there is none).
    private static func handleImage(_ element: Element, budget: inout ImageBudget) {
        let src = (try? element.attr("src")) ?? ""
        if src.hasPrefix("http://") || src.hasPrefix("https://") {
            return
        }
        if src.lowercased().hasPrefix("data:") {
            chargeDataURI(src, budget: &budget, orReplace: element)
            return
        }
        if let base = budget.baseDirectory, let embedded = embeddedLocalImage(src: src, baseDirectory: base, budget: &budget) {
            try? element.attr("src", embedded)
            return
        }
        replaceWithAlt(element)
    }

    private static func chargeDataURI(_ src: String, budget: inout ImageBudget, orReplace element: Element) {
        let bytes = dataURIByteCount(src)
        guard bytes > 0, bytes <= budget.remaining else {
            replaceWithAlt(element)
            return
        }
        budget.remaining -= bytes
    }

    /// Approximate decoded size of a `data:` URI payload. Base64 is 4 characters per 3 bytes.
    private static func dataURIByteCount(_ src: String) -> Int {
        guard let comma = src.firstIndex(of: ",") else { return src.utf8.count }
        let payload = src[src.index(after: comma)...]
        let header = src[..<comma]
        if header.lowercased().contains(";base64") {
            let chars = payload.reduce(0) { $1.isWhitespace ? $0 : $0 + 1 }
            return chars * 3 / 4
        }
        return payload.utf8.count
    }

    /// Reads a relative image next to the document and returns a `data:` URI, or nil.
    /// Paths that leave the document folder, are not raster images, or cannot be read
    /// (including a sandbox denial) are skipped so the caller can fall back to alt text.
    private static func embeddedLocalImage(src: String, baseDirectory: URL, budget: inout ImageBudget) -> String? {
        guard budget.remaining > 0 else { return nil }
        guard HTMLSanitizer.scheme(of: src) == nil, !src.hasPrefix("/"), !src.hasPrefix("#"),
              !src.hasPrefix("//") else { return nil }
        let path = src.split(separator: "?", maxSplits: 1).first?.split(separator: "#", maxSplits: 1).first
            .map(String.init) ?? src
        guard let decoded = path.removingPercentEncoding, !decoded.isEmpty, !decoded.contains("\0") else { return nil }

        let root = baseDirectory.standardizedFileURL.resolvingSymlinksInPath()
        let file = root.appendingPathComponent(decoded).standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard file.path.hasPrefix(rootPath) else { return nil }

        let ext = file.pathExtension.lowercased()
        guard let mime = mimeType(forImageExtension: ext) else { return nil }
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize, size > 0,
              size <= budget.remaining else { return nil }
        guard let data = try? Data(contentsOf: file) else { return nil }
        // Charge the pasteboard payload, not just the file: base64 grows the HTML by about a third.
        let encoded = "data:\(mime);base64," + data.base64EncodedString()
        guard encoded.utf8.count <= budget.remaining else { return nil }
        budget.remaining -= encoded.utf8.count
        return encoded
    }

    /// Raster types the sanitizer also accepts as `data:` image URLs. SVG is left out.
    private static func mimeType(forImageExtension ext: String) -> String? {
        switch ext {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "bmp": return "image/bmp"
        case "avif": return "image/avif"
        case "ico": return "image/x-icon"
        default: return nil
        }
    }

    private static func replaceWithAlt(_ element: Element) {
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
