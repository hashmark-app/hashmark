import AppKit
import SwiftSoup

/// Converts rich text from the clipboard (HTML from browsers and Notes, RTF from
/// TextEdit/Pages/Word) into clean markdown.
public enum HTMLToMarkdown {
    public static let maxDepth = 80
    public static let maxInputBytes = 4 * 1024 * 1024
    public static let maxImportBytes = 32 * 1024 * 1024

    public enum ConversionFailure: Error, Equatable, Sendable {
        case inputTooLarge
        case empty
        case parseError
    }

    public typealias ConversionResult = Result<String, ConversionFailure>

    /// Tags that make clipboard HTML worth converting. Code editors put plain
    /// `<div><span style=…>` HTML on the clipboard; that pastes as plain text instead.
    public static let structuralTags: Set<String> = ["h1", "h2", "h3", "h4", "h5", "h6", "a", "strong", "b", "em", "i", "li",
                                              "table", "blockquote", "img", "del", "s", "strike", "hr"]

    public static func isRich(_ html: String) -> Bool {
        guard html.utf8.count <= maxInputBytes,
              let document = try? SwiftSoup.parseBodyFragment(html), let body = document.body() else { return false }
        for tag in structuralTags where ((try? body.getElementsByTag(tag).size()) ?? 0) > 0 {
            if tag == "a", ((try? body.select("a[href]").size()) ?? 0) == 0 { continue }
            return true
        }
        return false
    }

    public static func convert(_ html: String) -> String? {
        guard html.utf8.count <= maxInputBytes,
              let document = try? SwiftSoup.parseBodyFragment(html), let body = document.body() else { return nil }
        return convertBody(body)
    }

    public static func convertForImport(_ html: String) -> ConversionResult {
        guard html.utf8.count <= maxImportBytes else { return .failure(.inputTooLarge) }
        guard let document = try? SwiftSoup.parseBodyFragment(html), let body = document.body() else {
            return .failure(.parseError)
        }
        guard let result = convertBody(body) else { return .failure(.empty) }
        return .success(result)
    }

    static func convertBody(_ body: Element) -> String? {
        var converter = Converter()
        let markdown = converter.blocks(of: body, depth: 0)
        let cleaned = markdown.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: Converter

    private struct Converter {
        static let blockTags: Set<String> = ["p", "div", "section", "article", "header", "footer", "main", "aside", "nav",
                                             "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "blockquote", "pre",
                                             "table", "hr", "figure", "figcaption", "dl", "dt", "dd", "body", "html"]
        static let ignored: Set<String> = ["script", "style", "head", "title", "meta", "link", "noscript", "template",
                                           "iframe", "object", "embed", "svg", "math", "button", "input", "select", "textarea"]

        static let wrapperTags: Set<String> = ["b", "strong", "span", "font", "em", "i", "u"]

        /// `<br>` becomes a two-space hard break. Two in a row mean a paragraph break, a break at
        /// either end of a block means nothing, and the space after a break is layout.
        static func tidyBreaks(_ text: String) -> String {
            text.replacingOccurrences(of: #"(?: {2}\n ?){2,}"#, with: "\n\n", options: .regularExpression)
                .replacingOccurrences(of: #"( {2}\n) +"#, with: "$1", options: .regularExpression)
        }

        private func hasBlockChild(_ element: Element) -> Bool {
            element.children().array().contains { Self.blockTags.contains($0.tagNameNormal()) }
        }

        /// Block-level markdown for an element's children.
        mutating func blocks(of element: Element, depth: Int) -> String {
            guard depth < HTMLToMarkdown.maxDepth else { return escape(collapse((try? element.text()) ?? "")) + "\n\n" }
            var out = ""
            var inline = ""
            func flush() {
                let text = Self.tidyBreaks(inline).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { out += text + "\n\n" }
                inline = ""
            }
            for node in element.getChildNodes() {
                if let text = node as? TextNode {
                    inline += escape(collapse(text.getWholeText()))
                    continue
                }
                guard let child = node as? Element else { continue }
                let tag = child.tagNameNormal()
                if Self.ignored.contains(tag) { continue }
                if Self.blockTags.contains(tag) {
                    flush()
                    out += block(child, tag: tag, depth: depth + 1)
                } else if Self.wrapperTags.contains(tag), hasBlockChild(child) {
                    // Google Docs wraps the whole selection in `<b style="font-weight:normal">`.
                    // An inline wrapper around blocks is only a container: convert what is inside.
                    flush()
                    out += blocks(of: child, depth: depth + 1)
                } else {
                    inline += self.inline(child, depth: depth + 1)
                }
            }
            flush()
            return out
        }

        mutating func block(_ element: Element, tag: String, depth: Int) -> String {
            switch tag {
            case "h1", "h2", "h3", "h4", "h5", "h6":
                let level = Int(String(tag.last!)) ?? 1
                let text = Self.tidyBreaks(inlineChildren(element, depth: depth)).trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "  \n", with: " ")
                return text.isEmpty ? "" : String(repeating: "#", count: level) + " " + text + "\n\n"
            case "ul", "ol":
                return list(element, ordered: tag == "ol", depth: depth, indent: "") + "\n"
            case "blockquote":
                let inner = blocks(of: element, depth: depth).trimmingCharacters(in: .whitespacesAndNewlines)
                return inner.split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") + "\n\n"
            case "pre":
                let code = (try? element.select("code").first()) ?? nil
                let language = (code.map { (try? $0.className()) ?? "" } ?? "")
                    .split(separator: " ").first { $0.hasPrefix("language-") }.map { String($0.dropFirst(9)) } ?? ""
                var text = wholeText(code ?? element)
                if text.hasSuffix("\n") { text.removeLast() }
                let fence = text.contains("```") ? "~~~" : "```"
                return fence + language + "\n" + text + "\n" + fence + "\n\n"
            case "table":
                return table(element) + "\n"
            case "hr":
                return "---\n\n"
            case "li":
                return list(element, ordered: false, depth: depth, indent: "", single: true) + "\n"
            default:
                return blocks(of: element, depth: depth)
            }
        }

        static let structuralBlockTags: Set<String> = ["pre", "blockquote", "table", "hr"]

        mutating func list(_ element: Element, ordered: Bool, depth: Int, indent: String, single: Bool = false) -> String {
            var out = ""
            var number = Int((try? element.attr("start")) ?? "") ?? 1
            let items = single ? [element] : element.children().array().filter { $0.tagNameNormal() == "li" }
            for item in items {
                let marker = ordered ? "\(number). " : "- "
                let continuation = indent + String(repeating: " ", count: marker.count)
                number += 1
                var parts: [ListItemPart] = []
                for node in item.getChildNodes() {
                    if let el = node as? Element {
                        let tag = el.tagNameNormal()
                        if Self.ignored.contains(tag) { continue }
                        if ["ul", "ol"].contains(tag) {
                            parts.append(.nested(list(el, ordered: tag == "ol", depth: depth + 1, indent: continuation)))
                        } else if Self.structuralBlockTags.contains(tag) {
                            parts.append(.block(block(el, tag: tag, depth: depth + 1)))
                        } else if Self.blockTags.contains(tag) {
                            if hasStructuralDescendant(el) {
                                parts.append(.block(blocks(of: el, depth: depth + 1)))
                            } else {
                                parts.append(.inline(inlineChildren(el, depth: depth + 1)))
                            }
                        } else {
                            parts.append(.inline(self.inline(el, depth: depth + 1)))
                        }
                    } else if let textNode = node as? TextNode {
                        parts.append(.inline(escape(collapse(textNode.getWholeText()))))
                    }
                }
                var firstLine = ""
                var trailing = ""
                var seenBlock = false
                for part in parts {
                    switch part {
                    case .inline(let text):
                        if seenBlock {
                            let trimmed = text.trimmingCharacters(in: .whitespaces)
                            if !trimmed.isEmpty {
                                trailing += "\n\n" + continuation + trimmed
                            }
                        } else {
                            firstLine += text
                        }
                    case .block(let md):
                        seenBlock = true
                        let trimmed = md.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { continue }
                        let indented = trimmed.split(separator: "\n", omittingEmptySubsequences: false)
                            .map { $0.isEmpty ? "" : continuation + $0 }.joined(separator: "\n")
                        trailing += "\n\n" + indented
                    case .nested(let md):
                        seenBlock = true
                        let trimmed = md.trimmingCharacters(in: .newlines)
                        if !trimmed.isEmpty { trailing += "\n" + trimmed }
                    }
                }
                var line = Self.tidyBreaks(firstLine).trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\n", with: "\n" + continuation)
                if let checkbox = try? item.select("> input[type=checkbox]").first() {
                    line = (checkbox.hasAttr("checked") ? "[x] " : "[ ] ") + line
                }
                out += indent + marker + line + trailing + "\n"
            }
            return out
        }

        private func hasStructuralDescendant(_ element: Element) -> Bool {
            for child in element.children().array() {
                let tag = child.tagNameNormal()
                if Self.structuralBlockTags.contains(tag) || ["ul", "ol"].contains(tag) { return true }
                if hasStructuralDescendant(child) { return true }
            }
            return false
        }

        private enum ListItemPart {
            case inline(String)
            case block(String)
            case nested(String)
        }

        mutating func inlineChildren(_ element: Element, depth: Int) -> String {
            var out = ""
            for node in element.getChildNodes() {
                if let text = node as? TextNode { out += escape(collapse(text.getWholeText())) }
                else if let child = node as? Element { out += inline(child, depth: depth + 1) }
            }
            return out
        }

        mutating func inline(_ element: Element, depth: Int) -> String {
            let tag = element.tagNameNormal()
            guard depth < HTMLToMarkdown.maxDepth, !Self.ignored.contains(tag) else { return "" }
            func wrap(_ marker: String) -> String {
                let inner = inlineChildren(element, depth: depth)
                let trimmed = inner.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { return inner }
                let lead = String(inner.prefix { $0 == " " }), trail = String(inner.reversed().prefix { $0 == " " })
                return lead + marker + trimmed + marker + trail
            }
            switch tag {
            case "strong", "b":
                // `<b style="font-weight:normal">` is how Google Docs marks its container, not bold text.
                let style = ((try? element.attr("style")) ?? "").lowercased().replacingOccurrences(of: " ", with: "")
                if style.contains("font-weight:normal") || style.contains("font-weight:400") {
                    return inlineChildren(element, depth: depth)
                }
                return wrap("**")
            case "em", "i", "cite": return wrap("_")
            case "del", "s", "strike": return wrap("~~")
            case "code", "kbd", "samp", "tt":
                let text = collapse(wholeText(element))
                let fence = text.contains("`") ? "``" : "`"
                return fence + text + fence
            // A hard break is two trailing spaces: a backslash would show as a stray `\` in the editor.
            case "br": return "  \n"
            case "a":
                let text = inlineChildren(element, depth: depth).trimmingCharacters(in: .whitespaces)
                guard let href = safeURL((try? element.attr("href")) ?? ""), !href.hasPrefix("#") else { return text }
                return text.isEmpty ? "<\(href)>" : "[\(text)](\(href))"
            case "img":
                guard let src = safeURL((try? element.attr("src")) ?? ""), src.lowercased().hasPrefix("http") else { return "" }
                return "![\(escape((try? element.attr("alt")) ?? ""))](\(src))"
            default:
                // A styled span: honour bold/italic from inline styles (Google Docs, Notes).
                let style = ((try? element.attr("style")) ?? "").lowercased().replacingOccurrences(of: " ", with: "")
                if style.contains("font-weight:bold") || style.contains("font-weight:700") || style.contains("font-weight:600") {
                    return wrap("**")
                }
                if style.contains("font-style:italic") { return wrap("_") }
                return inlineChildren(element, depth: depth)
            }
        }

        func table(_ element: Element) -> String {
            let rows = ((try? element.select("tr").array()) ?? []).map { row in
                row.children().array().filter { ["td", "th"].contains($0.tagNameNormal()) }
                    .map { collapse((try? $0.text()) ?? "") }
            }.filter { !$0.isEmpty }
            return rows.isEmpty ? "" : MarkdownTable.markdown(rows)
        }

        func wholeText(_ element: Element) -> String {
            var out = ""
            var stack: [Node] = [element]
            while let node = stack.popLast() {
                if let text = node as? TextNode { out += text.getWholeText() }
                else if let el = node as? Element {
                    if el.tagNameNormal() == "br" { out += "\n" }
                    stack.append(contentsOf: el.getChildNodes().reversed())
                }
            }
            return out
        }

        func collapse(_ text: String) -> String {
            text.replacingOccurrences(of: #"[ \t\r\n\x{00A0}]+"#, with: " ", options: .regularExpression)
        }

        func escape(_ text: String) -> String {
            var out = ""
            for c in text {
                if "\\`*_[]<".contains(c) { out.append("\\") }
                out.append(c)
            }
            return out
        }

        func safeURL(_ raw: String) -> String? {
            guard let url = HTMLSanitizer.sanitizeURL(raw, for: .link), !url.isEmpty else { return nil }
            return url.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: ")", with: "%29")
        }
    }

    // MARK: RTF / Attributed String

    /// RTF (TextEdit, Pages, Word) → markdown: bold, italic, links, headings (larger text) and lists.
    public static func convert(rtf data: Data) -> String? {
        guard data.count <= maxInputBytes,
              let attributed = NSAttributedString(rtf: data, documentAttributes: nil), attributed.length > 0 else { return nil }
        return convert(attributed: attributed)
    }

    /// Attributed string → markdown. Used by the RTF paste path and the .doc/.rtfd importers.
    public static func convert(attributed: NSAttributedString) -> String? {
        guard attributed.length > 0, !isMostlyMonospaced(attributed) else { return nil }
        let ns = attributed.string as NSString
        let bodySize = mostCommonFontSize(attributed)
        var lines: [String] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: .byParagraphs) { _, range, _, _ in
            guard range.length > 0 else { lines.append(""); return }
            var line = ""
            var maxSize: CGFloat = 0
            attributed.enumerateAttributes(in: range) { attrs, run, _ in
                var text = Converter().escape(ns.substring(with: run))
                let font = attrs[.font] as? NSFont
                maxSize = max(maxSize, font?.pointSize ?? 0)
                let traits = font.map { NSFontManager.shared.traits(of: $0) } ?? []
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    if traits.contains(.boldFontMask) { text = text.replacingOccurrences(of: trimmed, with: "**\(trimmed)**") }
                    if traits.contains(.italicFontMask) { text = text.replacingOccurrences(of: trimmed, with: "_\(trimmed)_") }
                    if let link = (attrs[.link] as? URL)?.absoluteString ?? (attrs[.link] as? String),
                       let safe = HTMLSanitizer.sanitizeURL(link, for: .link) {
                        text = "[\(trimmed)](\(safe))"
                    }
                }
                line += text
            }
            let style = attributed.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            if let list = style?.textLists.last {
                let marker = list.markerFormat.rawValue.contains("decimal") ? "1. " : "- "
                let indent = String(repeating: "  ", count: max(0, (style?.textLists.count ?? 1) - 1))
                // Drop the list marker AppKit puts in the text ("\t•\t").
                line = line.replacingOccurrences(of: #"^\t?[^\t]*\t"#, with: "", options: .regularExpression)
                line = indent + marker + line
            } else if bodySize > 0, maxSize >= bodySize * 1.6 {
                line = "# " + line.replacingOccurrences(of: "**", with: "")
            } else if bodySize > 0, maxSize >= bodySize * 1.25 {
                line = "## " + line.replacingOccurrences(of: "**", with: "")
            }
            lines.append(line)
        }
        // Paragraphs need a blank line between them in markdown; list items don't.
        var text = ""
        let isItem: (String) -> Bool = { $0.range(of: #"^\s*(- |\d+\. )"#, options: .regularExpression) != nil }
        for (index, line) in lines.enumerated() {
            if index > 0 { text += isItem(line) && isItem(lines[index - 1]) ? "\n" : "\n\n" }
            text += line
        }
        text = text.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public static func convertForImport(attributed: NSAttributedString) -> ConversionResult {
        guard attributed.length > 0 else { return .failure(.empty) }
        guard !isMostlyMonospaced(attributed) else { return .failure(.empty) }
        guard let result = convert(attributed: attributed) else { return .failure(.empty) }
        return .success(result)
    }

    private static func isMostlyMonospaced(_ text: NSAttributedString) -> Bool {
        var mono = 0, total = 0
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            total += range.length
            if (value as? NSFont)?.isFixedPitch == true { mono += range.length }
        }
        return total > 0 && mono * 2 > total
    }

    private static func mostCommonFontSize(_ text: NSAttributedString) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let font = value as? NSFont { counts[font.pointSize, default: 0] += range.length }
        }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }
}
