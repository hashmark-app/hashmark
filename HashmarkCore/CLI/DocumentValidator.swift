import Foundation

/// Problems a reader would see in a rendered document, with the source line each is on:
/// math KaTeX can't typeset, Mermaid diagrams that don't parse, tables GFM won't build (or
/// builds with cells dropped), and relative links or anchors that lead nowhere.
///
/// Read-only. Mermaid needs a web page to parse, so its check is supplied by the caller
/// (`MCPServer.Host.checkDiagrams`); everything else runs here.
public enum DocumentValidator {
    public struct Problem: Equatable {
        public enum Kind: String { case math, mermaid, table, link, anchor }
        public var kind: Kind
        /// 1-based source line (of the block the problem is in).
        public var line: Int
        public var message: String
        /// A link's or anchor's target as written (`#x`, `a.md`): finds the line it's on.
        var target: String?

        public init(kind: Kind, line: Int, message: String) {
            self.kind = kind
            self.line = line
            self.message = message
        }

        init(kind: Kind, line: Int, message: String, target: String) {
            self.init(kind: kind, line: line, message: message)
            self.target = target
        }

        public var json: [String: Any] { ["kind": kind.rawValue, "line": line, "message": message] }
    }

    /// A Mermaid block: its source and the line of its opening fence.
    public struct Diagram: Equatable {
        public var source: String
        public var line: Int
    }

    /// Everything except Mermaid. `directory`: where relative links resolve from (nil: they
    /// aren't checked, and `checkedLinks` is false).
    public static func check(_ text: String, directory: URL?) -> (problems: [Problem], checkedLinks: Bool) {
        let html = MarkdownRenderer.renderSafely(text).html
        let marks = LineMarks(html)
        var problems = mathProblems(html, marks) + tableProblems(text)
        var targets = anchorProblems(html, marks)
        if let directory { targets += linkProblems(html, marks, directory: directory) }
        problems += refiningLines(targets, in: text)
        problems.sort { ($0.line, $0.kind.rawValue) < ($1.line, $1.kind.rawValue) }
        return (problems, directory != nil)
    }

    // MARK: Math

    private static let mathError = try! NSRegularExpression(pattern: #"<code class="mdr-math-error" title="([^"]*)""#)

    static func mathProblems(_ html: String, _ marks: LineMarks) -> [Problem] {
        matches(mathError, in: html).map { match, offset in
            Problem(kind: .math, line: marks.line(at: offset), message: unescape(match[1]))
        }
    }

    // MARK: Links and anchors

    private static let linkTarget = try! NSRegularExpression(pattern: #"<(a|img)\b[^>]*?\s(href|src)="([^"]*)""#)
    private static let idAttribute = try! NSRegularExpression(pattern: #"\s(?:id|name)="([^"]*)""#)

    static func linkProblems(_ html: String, _ marks: LineMarks, directory: URL) -> [Problem] {
        var problems: [Problem] = []
        for (match, offset) in matches(linkTarget, in: html) {
            let target = unescape(match[3])
            guard !target.isEmpty, !target.hasPrefix("#"), HTMLSanitizer.scheme(of: target) == nil,
                  !target.hasPrefix("/"), !target.hasPrefix("//") else { continue }
            let pathPart = String(target.prefix { $0 != "#" && $0 != "?" })
            guard !pathPart.isEmpty else { continue }
            let decoded = pathPart.removingPercentEncoding ?? pathPart
            let file = directory.appendingPathComponent(decoded).standardizedFileURL
            if !FileManager.default.fileExists(atPath: file.path) {
                let what = match[1] == "img" ? "image" : "link"
                problems.append(Problem(kind: .link, line: marks.line(at: offset),
                                        message: "\(what) target not found: \(target)", target: target))
            }
        }
        return problems
    }

    static func anchorProblems(_ html: String, _ marks: LineMarks) -> [Problem] {
        let ids = Set(matches(idAttribute, in: html).map { unescape($0.0[1]) })
        var problems: [Problem] = []
        for (match, offset) in matches(linkTarget, in: html) where match[1] == "a" {
            let target = unescape(match[3])
            guard target.hasPrefix("#"), target.count > 1 else { continue }
            let anchor = String(target.dropFirst())
            let decoded = anchor.removingPercentEncoding ?? anchor
            if !ids.contains(anchor) && !ids.contains(decoded) {
                problems.append(Problem(kind: .anchor, line: marks.line(at: offset),
                                        message: "no heading or anchor named \(target) in this document", target: target))
            }
        }
        return problems
    }

    /// A link's problem is found in its block, whose first line is all the HTML knows; the
    /// target may be written on a later line of the same paragraph: report the line it's on.
    static func refiningLines(_ problems: [Problem], in text: String) -> [Problem] {
        let lines = text.components(separatedBy: "\n")
        return problems.map { problem in
            guard let target = problem.target, problem.line >= 1, problem.line <= lines.count else { return problem }
            var refined = problem
            for index in (problem.line - 1)..<min(lines.count, problem.line - 1 + 200)
                where lines[index].contains("](\(target)") || lines[index].contains("]: \(target)") || lines[index].contains("\"\(target)\"") {
                refined.line = index + 1
                break
            }
            return refined
        }
    }

    // MARK: Tables

    private static let delimiterRow = try! NSRegularExpression(
        pattern: #"^\s{0,3}\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)

    /// Cells of a table row: split on unescaped pipes, without the optional outer ones.
    static func cells(_ row: String) -> Int {
        var line = row.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") && !line.hasSuffix("\\|") { line.removeLast() }
        var count = 1
        var escaped = false
        for character in line {
            if escaped { escaped = false; continue }
            if character == "\\" { escaped = true } else if character == "|" { count += 1 }
        }
        return count
    }

    static func tableProblems(_ text: String) -> [Problem] {
        let lines = sourceLines(text)
        var problems: [Problem] = []
        var index = 0
        func isDelimiter(_ s: String) -> Bool {
            s.contains("-") && delimiterRow.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        func looksLikeRow(_ s: String) -> Bool {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.count > 1 && t.hasPrefix("|") && t.hasSuffix("|")
        }
        while index < lines.count {
            let (row, inCode) = lines[index]
            guard !inCode, row.contains("|") else { index += 1; continue }
            if index + 1 < lines.count, !lines[index + 1].inCode, isDelimiter(lines[index + 1].text) {
                let header = cells(row), delimiter = cells(lines[index + 1].text)
                if header != delimiter {
                    problems.append(Problem(kind: .table, line: index + 1,
                        message: "the header has \(header) cells but the delimiter row has \(delimiter): this isn't shown as a table"))
                    index += 2
                    continue
                }
                var body = index + 2
                while body < lines.count, !lines[body].inCode {
                    let text = lines[body].text
                    let trimmed = text.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(">") || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { break }
                    let count = cells(text)
                    if count > header {
                        problems.append(Problem(kind: .table, line: body + 1,
                            message: "this row has \(count) cells but the header has \(header): the extra cells aren't shown"))
                    } else if count < header {
                        problems.append(Problem(kind: .table, line: body + 1,
                            message: "this row has \(count) cells but the header has \(header): the missing ones are empty"))
                    }
                    body += 1
                }
                index = body
                continue
            }
            // Rows of pipes with no delimiter row: they read as a table in the source, but render as text.
            if looksLikeRow(row), index + 1 < lines.count, !lines[index + 1].inCode, looksLikeRow(lines[index + 1].text),
               index == 0 || !looksLikeRow(lines[index - 1].text) || lines[index - 1].inCode {
                problems.append(Problem(kind: .table, line: index + 1,
                    message: "this looks like a table but has no delimiter row (| --- |) under its header: it's shown as text"))
                while index < lines.count, !lines[index].inCode, looksLikeRow(lines[index].text) { index += 1 }
                continue
            }
            index += 1
        }
        return problems
    }

    // MARK: Mermaid

    /// Mermaid blocks, with the line of each opening fence.
    public static func diagrams(in text: String) -> [Diagram] {
        var result: [Diagram] = []
        var open: (fence: String, line: Int, mermaid: Bool, body: [String])?
        for (number, line) in text.components(separatedBy: "\n").enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var current = open {
                if trimmed.hasPrefix(current.fence), trimmed.allSatisfy({ $0 == current.fence.first }) {
                    if current.mermaid { result.append(Diagram(source: current.body.joined(separator: "\n"), line: current.line)) }
                    open = nil
                } else {
                    current.body.append(line)
                    open = current
                }
                continue
            }
            if let fence = fenceOpening(trimmed) {
                let info = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces).lowercased()
                open = (fence, number + 1, info == "mermaid" || info.hasPrefix("mermaid "), [])
            }
        }
        return result
    }

    // MARK: Helpers

    /// Each line, and whether it's inside a fenced code block (fences count as inside).
    static func sourceLines(_ text: String) -> [(text: String, inCode: Bool)] {
        var fence: String?
        return text.components(separatedBy: "\n").map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let current = fence {
                if trimmed.hasPrefix(current), trimmed.allSatisfy({ $0 == current.first }) { fence = nil }
                return (line, true)
            }
            if let opening = fenceOpening(trimmed) { fence = opening; return (line, true) }
            return (line, false)
        }
    }

    private static func fenceOpening(_ trimmed: String) -> String? {
        for mark in ["`", "~"] {
            let run = trimmed.prefix { String($0) == mark }
            if run.count >= 3 { return String(run) }
        }
        return nil
    }

    /// Where each block with a source line starts in the HTML, to find a problem's line.
    struct LineMarks {
        private var offsets: [Int] = []
        private var lines: [Int] = []
        private static let attribute = try! NSRegularExpression(pattern: #"data-line="(\d+)""#)

        init(_ html: String) {
            let ns = html as NSString
            for match in Self.attribute.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                offsets.append(match.range.location)
                lines.append(Int(ns.substring(with: match.range(at: 1))) ?? 1)
            }
        }

        /// The line of the nearest block that starts before `offset` (1 if none).
        func line(at offset: Int) -> Int {
            var low = 0, high = offsets.count
            while low < high {
                let mid = (low + high) / 2
                if offsets[mid] < offset { low = mid + 1 } else { high = mid }
            }
            return low == 0 ? 1 : lines[low - 1]
        }
    }

    /// Each match's groups (0 = whole match) and its UTF-16 offset.
    private static func matches(_ regex: NSRegularExpression, in html: String) -> [([String], Int)] {
        let ns = html as NSString
        return regex.matches(in: html, range: NSRange(location: 0, length: ns.length)).map { match in
            ((0..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : ns.substring(with: match.range(at: $0)) },
             match.range.location)
        }
    }

    static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
