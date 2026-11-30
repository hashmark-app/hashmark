import Foundation

/// Source-level transforms applied before cmark parses the document.
///
/// Every transform preserves the number of lines, so cmark's source positions
/// (used for task checkboxes, scroll sync and the outline) stay correct.
public struct PreprocessedMarkdown {
    /// Markdown handed to cmark.
    public var source: String
    /// YAML front matter (without the `---` fences), if the document starts with one.
    public var frontMatter: String?
    /// Math found in the source, by placeholder index.
    public var math: [MathSpan] = []
    /// Random per-render token that makes placeholders unguessable by the document.
    public var nonce: String

    public struct MathSpan: Equatable {
        public let tex: String
        public let display: Bool
    }

    /// `mdrm<nonce>x<index>z` stands for `math[index]`.
    public var mathTokenPrefix: String { "mdrm\(nonce)x" }
    /// `mdrc<nonce>z` marks a continuation line of multi-line display math; removed on output.
    public var continuationToken: String { "mdrc\(nonce)z" }
}

public enum MarkdownPreprocessor {
    public static let maxMathSpans = 2_000
    public static let maxTeXLength = 10_000

    public static func process(_ markdown: String, nonce: String = makeNonce()) -> PreprocessedMarkdown {
        var result = PreprocessedMarkdown(source: markdown, nonce: nonce)
        var lines = splitLines(markdown)
        extractFrontMatter(&lines, into: &result)
        extractMath(&lines, into: &result)
        result.source = lines.map { $0.text + $0.terminator }.joined()
        return result
    }

    public static func makeNonce() -> String {
        String((0..<10).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! })
    }

    // MARK: Lines

    public struct Line {
        public var text: String
        public var terminator: String
    }

    /// Splits like cmark: LF, CR and CRLF all end a line.
    public static func splitLines(_ text: String) -> [Line] {
        var lines: [Line] = []
        var current = ""
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = iterator.next()
        while let scalar = pending {
            pending = iterator.next()
            if scalar == "\r" {
                if pending == "\n" {
                    pending = iterator.next()
                    lines.append(Line(text: current, terminator: "\r\n"))
                } else {
                    lines.append(Line(text: current, terminator: "\r"))
                }
                current = ""
            } else if scalar == "\n" {
                lines.append(Line(text: current, terminator: "\n"))
                current = ""
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        if !current.isEmpty { lines.append(Line(text: current, terminator: "")) }
        return lines
    }

    // MARK: Front matter

    /// GitHub renders a leading `---` … `---` YAML block as a table instead of markdown.
    private static func extractFrontMatter(_ lines: inout [Line], into result: inout PreprocessedMarkdown) {
        guard let first = lines.first, first.text.trimmingCharacters(in: .whitespaces) == "---",
              lines.count >= 2 else { return }
        let limit = min(lines.count, 1_000)
        for index in 1..<limit {
            let trimmed = lines[index].text.trimmingCharacters(in: .whitespaces)
            guard trimmed == "---" || trimmed == "..." else { continue }
            let body = lines[1..<index].map(\.text)
            // A thematic break followed by ordinary text is not front matter.
            guard body.contains(where: { $0.contains(":") }) else { return }
            result.frontMatter = body.joined(separator: "\n")
            for blank in 0...index { lines[blank].text = "" }
            return
        }
    }

    // MARK: Math

    private static let fence = try! NSRegularExpression(pattern: #"^[ \t]{0,3}(`{3,}|~{3,})"#)

    /// Replaces `$…$` and `$$…$$` math (outside code) with placeholder tokens.
    private static func extractMath(_ lines: inout [Line], into result: inout PreprocessedMarkdown) {
        // Fast path: no dollar signs at all.
        guard lines.contains(where: { $0.text.contains("$") }) else { return }

        var inFence: (marker: Character, count: Int)?
        var index = 0
        while index < lines.count {
            let text = lines[index].text
            if let match = fence.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                let marker = (text as NSString).substring(with: match.range(at: 1))
                if let open = inFence {
                    if marker.first == open.marker, marker.count >= open.count,
                       text.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == open.marker }) {
                        inFence = nil
                    }
                } else {
                    inFence = (marker.first!, marker.count)
                }
                index += 1
                continue
            }
            if inFence != nil || !text.contains("$") || result.math.count >= maxMathSpans {
                index += 1
                continue
            }
            index = replaceMath(startingAt: index, in: &lines, result: &result)
        }
    }

    /// Scans line `start` (and, for multi-line display math, the following lines).
    /// Returns the index of the next line to scan.
    private static func replaceMath(startingAt start: Int, in lines: inout [Line], result: inout PreprocessedMarkdown) -> Int {
        let chars = Array(lines[start].text)
        var output = ""
        var i = 0

        func backtickRun(at index: Int) -> Int {
            var n = 0
            while index + n < chars.count, chars[index + n] == "`" { n += 1 }
            return n
        }

        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                output.append(c); output.append(chars[i + 1]); i += 2
                continue
            }
            if c == "`" {
                // Inline code span: copy verbatim up to the matching backtick run.
                let run = backtickRun(at: i)
                var j = i + run
                var closed = -1
                while j < chars.count {
                    if chars[j] == "`" {
                        let r = backtickRun(at: j)
                        if r == run { closed = j; break }
                        j += r
                    } else { j += 1 }
                }
                let end = closed >= 0 ? closed + run : i + run
                output += String(chars[i..<end]); i = end
                continue
            }
            guard c == "$", result.math.count < maxMathSpans else { output.append(c); i += 1; continue }

            if i + 1 < chars.count, chars[i + 1] == "$" {
                // Display math: $$ … $$, possibly across lines.
                if let close = find("$$", in: chars, from: i + 2) {
                    let tex = String(chars[(i + 2)..<close])
                    if !tex.trimmingCharacters(in: .whitespaces).isEmpty, tex.count <= maxTeXLength {
                        output += token(for: tex, display: true, result: &result)
                        i = close + 2
                        continue
                    }
                } else {
                    // Look for the closing $$ on a later line.
                    var texLines = [String(chars[(i + 2)...])]
                    var j = start + 1
                    var found: (line: Int, rest: String)?
                    while j < lines.count, j - start <= 500 {
                        // Lines inside a quote or list carry its prefix; it isn't part of the TeX.
                        let text = stripContainerPrefix(lines[j].text)
                        if let range = text.range(of: "$$") {
                            texLines.append(String(text[..<range.lowerBound]))
                            found = (j, String(text[range.upperBound...]))
                            break
                        }
                        if text.trimmingCharacters(in: .whitespaces).isEmpty { break } // blank line ends the attempt
                        texLines.append(text)
                        j += 1
                    }
                    let tex = texLines.joined(separator: "\n")
                    if let found, !tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, tex.count <= maxTeXLength {
                        output += token(for: tex, display: true, result: &result)
                        // Keep the line count: each consumed line becomes a continuation marker.
                        for k in (start + 1)...found.line {
                            lines[k].text = result.continuationToken + (k == found.line ? found.rest : "")
                        }
                        lines[start].text = output
                        // The rest of the closing line may contain more math.
                        if found.rest.contains("$") {
                            _ = replaceTail(line: found.line, prefixLength: result.continuationToken.count, lines: &lines, result: &result)
                        }
                        return found.line + 1
                    }
                }
                output += "$$"; i += 2
                continue
            }

            // Inline math: $x$ — opening $ not followed by whitespace, closing $ not
            // preceded by whitespace and not followed by a digit (so "$5 and $10" stays text).
            guard i + 1 < chars.count, !chars[i + 1].isWhitespace else { output.append(c); i += 1; continue }
            var j = i + 1
            var close = -1
            while j < chars.count {
                if chars[j] == "\\" { j += 2; continue }
                if chars[j] == "$" {
                    if !chars[j - 1].isWhitespace, !(j + 1 < chars.count && chars[j + 1].isNumber),
                       !(j + 1 < chars.count && chars[j + 1] == "$") {
                        close = j
                    }
                    break
                }
                j += 1
            }
            if close > i + 1, close - i - 1 <= maxTeXLength {
                output += token(for: String(chars[(i + 1)..<close]), display: false, result: &result)
                i = close + 1
            } else {
                output.append(c); i += 1
            }
        }
        lines[start].text = output
        return start + 1
    }

    /// Re-scans the remainder of a line after a multi-line math block closed on it.
    private static func replaceTail(line: Int, prefixLength: Int, lines: inout [Line], result: inout PreprocessedMarkdown) -> Int {
        let full = lines[line].text
        let head = String(full.prefix(prefixLength))
        lines[line].text = String(full.dropFirst(prefixLength))
        let next = replaceMath(startingAt: line, in: &lines, result: &result)
        lines[line].text = head + lines[line].text
        return next
    }

    private static func stripContainerPrefix(_ text: String) -> String {
        var s = Substring(text)
        while let first = s.first, first == " " || first == "\t" || first == ">" { s = s.dropFirst() }
        return String(s)
    }

    private static func find(_ needle: String, in chars: [Character], from start: Int) -> Int? {
        let n = Array(needle)
        guard start <= chars.count - n.count else { return nil }
        var i = start
        while i <= chars.count - n.count {
            if chars[i] == "\\" { i += 2; continue }
            if Array(chars[i..<(i + n.count)]) == n { return i }
            i += 1
        }
        return nil
    }

    private static func token(for tex: String, display: Bool, result: inout PreprocessedMarkdown) -> String {
        result.math.append(.init(tex: tex, display: display))
        return result.mathTokenPrefix + String(result.math.count - 1) + "z"
    }
}
