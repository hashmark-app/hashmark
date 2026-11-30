import Foundation

/// Splits rendered preview HTML into consecutive parts at top-level block boundaries, so a very
/// large document can be printed to PDF in parts (WebKit's printing time grows much faster than
/// the document: a 10 MB document took 24 minutes in one job).
///
/// Parts are cut, where possible, just before a section heading (`h1`–`h3`): each part starts a
/// new page, and a new page before a section is where a reader expects one. Joined back
/// together, the parts are exactly the original HTML.
public enum HTMLChunker {
    /// - Parameters:
    ///   - targetBytes: a part is cut at the first heading after it reaches this many UTF-8 bytes...
    ///   - maxBytes: ...or before any block once it reaches this many (no heading in sight).
    public static func parts(of html: String, targetBytes: Int, maxBytes: Int? = nil) -> [String] {
        let bytes = Array(html.utf8)
        guard bytes.count > targetBytes else { return [html] }
        let hardLimit = maxBytes ?? targetBytes * 3
        let blocks = topLevelBlockStarts(bytes)
        var parts: [String] = []
        var partStart = 0
        for start in blocks where start > partStart {
            let size = start - partStart
            guard size >= targetBytes else { continue }
            if size >= hardLimit || isSectionHeading(bytes, at: start) {
                parts.append(String(decoding: bytes[partStart..<start], as: UTF8.self))
                partStart = start
            }
        }
        parts.append(String(decoding: bytes[partStart...], as: UTF8.self))
        return parts
    }

    /// Byte offsets where top-level nodes (elements, or runs of text) begin.
    static func topLevelBlockStarts(_ b: [UInt8]) -> [Int] {
        var starts: [Int] = []
        var depth = 0
        var i = 0
        let n = b.count
        let lt = UInt8(ascii: "<"), gt = UInt8(ascii: ">"), slash = UInt8(ascii: "/"), bang = UInt8(ascii: "!")
        while i < n {
            if depth == 0, !isSpace(b[i]) { starts.append(i) }
            guard b[i] == lt, i + 1 < n else {
                // Text: up to the next tag.
                i += 1
                while i < n, b[i] != lt { i += 1 }
                continue
            }
            if b[i + 1] == bang {
                // Comment, or a declaration such as <!DOCTYPE> or <![CDATA[.
                if matches(b, at: i, "<!--") {
                    i = (find(b, "-->", from: i + 4) ?? n - 3) + 3
                } else if matches(b, at: i, "<![CDATA[") {
                    i = (find(b, "]]>", from: i + 9) ?? n - 3) + 3
                } else {
                    i = (indexOf(b, gt, from: i) ?? n - 1) + 1
                }
                continue
            }
            let closing = b[i + 1] == slash
            let nameStart = i + (closing ? 2 : 1)
            var nameEnd = nameStart
            while nameEnd < n, isNameByte(b[nameEnd]) { nameEnd += 1 }
            guard nameEnd > nameStart else { i += 1; continue } // a stray "<" in text
            let name = String(decoding: b[nameStart..<nameEnd], as: UTF8.self).lowercased()
            // The end of the tag, skipping quoted attribute values.
            var j = nameEnd
            var quote: UInt8 = 0
            while j < n {
                let c = b[j]
                if quote != 0 { if c == quote { quote = 0 } } else if c == 0x22 || c == 0x27 { quote = c } else if c == gt { break }
                j += 1
            }
            let selfClosing = j > 0 && j < n && b[j - 1] == slash
            i = min(j + 1, n)
            if closing {
                depth = max(0, depth - 1)
            } else if selfClosing || voidElements.contains(name) {
                // No content, no closing tag.
            } else if rawTextElements.contains(name) {
                // Content isn't markup: skip to the closing tag.
                let close = Array("</\(name)".utf8)
                var k = i
                while k < n, !matchesCaseInsensitive(b, at: k, close) { k += 1 }
                i = min((indexOf(b, gt, from: k) ?? n - 1) + 1, n)
            } else {
                depth += 1
            }
        }
        return starts
    }

    private static let voidElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input",
                                                    "link", "meta", "param", "source", "track", "wbr"]
    private static let rawTextElements: Set<String> = ["script", "style", "textarea", "title", "xmp"]

    private static func isSectionHeading(_ b: [UInt8], at i: Int) -> Bool {
        guard i + 3 < b.count, b[i] == UInt8(ascii: "<"), b[i + 1] | 0x20 == UInt8(ascii: "h") else { return false }
        let level = b[i + 2]
        let after = b[i + 3]
        return level >= UInt8(ascii: "1") && level <= UInt8(ascii: "3") && (after == UInt8(ascii: ">") || isSpace(after))
    }

    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C }
    private static func isNameByte(_ c: UInt8) -> Bool {
        (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39) || c == 0x2D || c == 0x3A || c == 0x5F
    }
    private static func indexOf(_ b: [UInt8], _ c: UInt8, from: Int) -> Int? {
        var i = from
        while i < b.count { if b[i] == c { return i }; i += 1 }
        return nil
    }
    private static func matches(_ b: [UInt8], at i: Int, _ s: String) -> Bool {
        let p = Array(s.utf8)
        return i + p.count <= b.count && Array(b[i..<(i + p.count)]) == p
    }
    private static func matchesCaseInsensitive(_ b: [UInt8], at i: Int, _ p: [UInt8]) -> Bool {
        guard i + p.count <= b.count else { return false }
        for k in 0..<p.count where b[i + k] | 0x20 != p[k] | 0x20 { return false }
        return true
    }
    private static func find(_ b: [UInt8], _ s: String, from: Int) -> Int? {
        let p = Array(s.utf8)
        guard let first = p.first else { return nil }
        var i = from
        while i + p.count <= b.count {
            if b[i] == first, Array(b[i..<(i + p.count)]) == p { return i }
            i += 1
        }
        return nil
    }
}
