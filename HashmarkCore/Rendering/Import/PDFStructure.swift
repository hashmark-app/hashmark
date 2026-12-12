import CoreGraphics
import Foundation

/// One line of text as PDFKit lays it out: where it sits on the page and the font it's set in.
/// Coordinates are PDF user space (the origin is the bottom left, y grows upward).
struct PDFLine: Equatable {
    var text: String
    var x: CGFloat
    var maxX: CGFloat
    var y: CGFloat
    var size: CGFloat
    var bold: Bool

    init(_ text: String, x: CGFloat = 72, maxX: CGFloat? = nil, y: CGFloat, size: CGFloat = 12, bold: Bool = false) {
        self.text = text
        self.x = x
        self.maxX = maxX ?? x + CGFloat(text.count) * size * 0.5
        self.y = y
        self.size = size
        self.bold = bold
    }
}

/// Turns a PDF's lines into Markdown blocks: headings from font size and weight, paragraphs
/// rejoined from their wrapped lines, lists, and no running headers, footers or page numbers.
/// It is conservative: a line is a heading only when it is clearly larger than the body text
/// (or short and bold), and when the geometry doesn't say a line starts something new it is
/// joined to the one before.
enum PDFStructure {
    enum Block: Equatable {
        case heading(Int, String)
        case paragraph(String)
        /// Text kept as it is (recognised from a scanned page).
        case raw(String)
        case item(level: Int, marker: String, text: String)
    }

    struct Context {
        var bodySize: CGFloat
        /// Larger sizes, descending, one per heading level (at most three).
        var headingSizes: [CGFloat]
        var pageHeight: CGFloat
        /// Header and footer lines, with digits normalised, that repeat across pages.
        var repeated: Set<String>

        init(bodySize: CGFloat, headingSizes: [CGFloat] = [], pageHeight: CGFloat = 792, repeated: Set<String> = []) {
            self.bodySize = bodySize
            self.headingSizes = headingSizes
            self.pageHeight = pageHeight
            self.repeated = repeated
        }
    }

    // MARK: Document-wide facts

    /// The size most of the text is set in, weighted by characters.
    static func bodySize(of pages: [[PDFLine]]) -> CGFloat {
        var counts: [CGFloat: Int] = [:]
        for line in pages.joined() where line.size > 0 {
            counts[rounded(line.size), default: 0] += line.text.count
        }
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }?.key ?? 12
    }

    /// The distinct sizes clearly above the body text, largest first, for levels 1 to 3.
    static func headingSizes(of pages: [[PDFLine]], bodySize: CGFloat) -> [CGFloat] {
        var sizes: Set<CGFloat> = []
        for line in pages.joined() where isLarge(line.size, body: bodySize) && line.text.count <= maxHeadingLength && canBeHeading(line.text) {
            sizes.insert(rounded(line.size))
        }
        var clusters: [CGFloat] = []
        for size in sizes.sorted(by: >) where clusters.last.map({ $0 - size >= 1 }) ?? true { clusters.append(size) }
        return Array(clusters.prefix(3))
    }

    static func repeatedLines(in pages: [[PDFLine]], pageHeight: CGFloat) -> Set<String> {
        guard pages.count >= 3 else { return [] }
        // Every page is looked at: books alternate the running header between left and right
        // pages, and sampling every other page would only ever see one of the two.
        var counts: [String: Int] = [:]
        for page in pages {
            var seen: Set<String> = []
            for line in page where inMargin(line, pageHeight: pageHeight) {
                let key = normalize(line.text)
                if !key.isEmpty, key.count < 200, seen.insert(key).inserted { counts[key, default: 0] += 1 }
            }
        }
        // A third of the pages: enough for a header that alternates sides, too many for a
        // chapter title that happens to sit high on its opening page.
        let threshold = max(3, Int((Double(pages.count) / 3).rounded(.up)))
        return Set(counts.filter { $0.value >= threshold }.keys)
    }

    /// PDFKit reports some lines in pieces: a section number in a hanging indent and its title,
    /// or a line broken at a font or spacing change. Pieces on one baseline are put back together
    /// when the gap between them is small, or when the left piece is only a section label ("2.",
    /// "2.1", "(a)", "B.") in the indent. Columns of a table are far apart and stay apart.
    static func joiningPiecesOnOneLine(_ lines: [PDFLine]) -> [PDFLine] {
        guard lines.count > 1 else { return lines }
        // Group into baselines, keeping the order the pieces came in.
        var groups: [[PDFLine]] = []
        for line in lines {
            if let index = groups.firstIndex(where: { abs($0[0].y - line.y) <= 2.5 }) {
                groups[index].append(line)
            } else {
                groups.append([line])
            }
        }
        var out: [PDFLine] = []
        for group in groups {
            var pieces = group.sorted { $0.x < $1.x }
            var merged: [PDFLine] = [pieces.removeFirst()]
            for piece in pieces {
                var last = merged[merged.count - 1]
                let gap = piece.x - last.maxX
                let size = max(last.size, piece.size)
                let label = isSectionLabel(last.text)
                if gap >= -1, gap <= size * 1.2 || (label && gap <= size * 3.5) {
                    last.text = last.text.trimmingCharacters(in: .whitespaces) + " " + piece.text.trimmingCharacters(in: .whitespaces)
                    last.maxX = max(last.maxX, piece.maxX)
                    // The style of the longer piece wins.
                    if piece.text.count > last.text.count {
                        last.bold = piece.bold
                        last.size = piece.size
                    }
                    merged[merged.count - 1] = last
                } else {
                    merged.append(piece)
                }
            }
            out.append(contentsOf: merged)
        }
        return out
    }

    /// "2.", "2.1", "3.3.1", "(a)", "(iii)", "B.": a label that sits in a hanging indent.
    static func isSectionLabel(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.range(of: #"^(\d{1,3}(\.\d{1,3})*\.|\d{1,3}(\.\d{1,3})+|\([a-z0-9]{1,4}\)|[A-Z]\.?)$"#, options: .regularExpression) != nil
    }

    // MARK: A page

    private enum Kind: Equatable {
        case heading(Int)
        case item(marker: String, text: String)
        case text
    }

    static func blocks(for page: [PDFLine], context: Context) -> [Block] {
        let lines = page.compactMap { line -> PDFLine? in
            var line = line
            line.text = removingLeader(line.text)
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { return nil }
            if inMargin(line, pageHeight: context.pageHeight),
               context.repeated.contains(normalize(text)) || isPageNumber(text) { return nil }
            // A line that is only a number, set larger than the text or in bold: the page number at
            // the right of, or under, a table-of-contents entry, which PDFKit reports on its own.
            if isPageNumber(text), line.bold || isLarge(line.size, body: context.bodySize) { return nil }
            return line
        }
        guard !lines.isEmpty else { return [] }

        let body = context.bodySize
        let bodyLines = lines.filter { abs($0.size - body) <= 0.75 }
        let pitch = linePitch(lines, body: body)
        let leftMargin = mode(bodyLines.map { ($0.x / 2).rounded() * 2 }) ?? lines.map(\.x).min() ?? 0
        let rightMargin = bodyLines.map(\.maxX).max() ?? lines.map(\.maxX).max() ?? 0
        func continuesBelow(_ i: Int) -> Bool {   // no paragraph gap between line i and line i + 1
            let gap = lines[i].y - lines[i + 1].y
            return gap > 0 && gap <= pitch * Self.paragraphGap
        }

        var kinds = [Kind](repeating: .text, count: lines.count)

        // Headings by size.
        for (i, line) in lines.enumerated() {
            if let level = sizeHeadingLevel(of: line, context: context) { kinds[i] = .heading(level) }
        }

        // Short bold lines at the body size are headings too, unless they are a run of bold text.
        let boldLevel = min(3, max(2, context.headingSizes.count + 1))
        var i = 0
        while i < lines.count {
            guard lines[i].bold else { i += 1; continue }
            var end = i
            while end + 1 < lines.count, lines[end + 1].bold, continuesBelow(end) { end += 1 }
            if end - i + 1 <= 2 {
                // Only where a block starts. A bold line in the middle of a paragraph (a bold
                // "HOWEVER, ..." that wraps) or one that goes on in lowercase is running text.
                var previousIsHeading = false
                if i > 0, case .heading = kinds[i - 1] { previousIsHeading = true }
                let startsBlock = i == 0 || previousIsHeading || !continuesBelow(i - 1)
                    || endsLikeASentence(lines[i - 1].text, allowColon: true)
                let first = lines[i].text.trimmingCharacters(in: .whitespaces).first
                let lowercaseStart = first?.isLowercase == true
                for j in i...end where startsBlock && !lowercaseStart {
                    let line = lines[j]
                    if kinds[j] == .text, line.size >= body * 0.95, line.size < body * 1.15 || !isLarge(line.size, body: body),
                       line.text.count <= maxBoldHeadingLength, canBeHeading(line.text), isHeadingLikeEnding(line.text),
                       parseMarker(line.text) == nil {
                        kinds[j] = .heading(boldLevel)
                    }
                }
            }
            i = end + 1
        }

        // Lists: bullets always, numbers only when they count up (or start at 1).
        var lastNumber: Int?
        for (i, line) in lines.enumerated() where kinds[i] == .text {
            guard let marker = parseMarker(line.text) else { lastNumber = nil; continue }
            if let number = Int(marker.marker.dropLast()) {
                let next = i + 1 < lines.count ? parseMarker(lines[i + 1].text).flatMap { Int($0.marker.dropLast()) } : nil
                guard number == 1 || number == (lastNumber ?? -2) + 1 || next == number + 1 else { continue }
                lastNumber = number
            }
            kinds[i] = .item(marker: marker.marker, text: marker.text)
        }
        let itemXs: [CGFloat] = lines.indices.compactMap { if case .item = kinds[$0] { return lines[$0].x } else { return nil } }

        var blocks: [Block] = []
        var paragraph: [PDFLine] = []
        var heading: (level: Int, lines: [PDFLine])?
        var item: (index: Int, line: PDFLine)?

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            blocks.append(.paragraph(join(paragraph.map(\.text))))
            paragraph = []
        }
        func flushHeading() {
            guard let h = heading else { return }
            let text = join(h.lines.map(\.text))
            // A "heading" that long is a paragraph set in a larger size.
            blocks.append(text.count <= maxHeadingLength * 2 ? .heading(h.level, text) : .paragraph(text))
            heading = nil
        }

        for (i, line) in lines.enumerated() {
            let gap = i > 0 ? lines[i - 1].y - line.y : 0
            let blockGap = i > 0 && (gap > pitch * Self.paragraphGap || gap <= 0)
            switch kinds[i] {
            case .heading(let level):
                flushParagraph(); item = nil
                if let h = heading, h.level == level, gap > 0, gap <= line.size * 1.8,
                   abs(h.lines[0].size - line.size) < 0.75, !endsLikeASentence(h.lines.last!.text, allowColon: false),
                   // "Acknowledgments 18" / "About the Author": two entries of a table of contents.
                   !endsWithANumber(h.lines.last!.text),
                   // "A. Documented APIs" under "3.3.1 APIs, ...": the next heading of a legal text.
                   !startsWithALabel(line.text) {
                    heading!.lines.append(line)
                } else {
                    flushHeading()
                    heading = (level, [line])
                }
            case .item(let marker, let text):
                flushHeading(); flushParagraph()
                blocks.append(.item(level: itemLevel(for: line, items: itemXs), marker: marker, text: text))
                item = (blocks.count - 1, line)
            case .text:
                flushHeading()
                if let current = item, !blockGap,
                   line.x > current.line.x + 3 || lines[i - 1].maxX >= rightMargin - body * 2,
                   case .item(let level, let marker, let text) = blocks[current.index] {
                    blocks[current.index] = .item(level: level, marker: marker, text: join([text, line.text]))
                    continue
                }
                item = nil
                if let last = paragraph.last,
                   startsNewParagraph(after: last, line: line, gap: gap, pitch: pitch, leftMargin: leftMargin, rightMargin: rightMargin, body: body) {
                    flushParagraph()
                }
                paragraph.append(line)
            }
        }
        flushHeading()
        flushParagraph()
        return blocks
    }

    /// Joins pages' blocks, merging a paragraph that runs across a page break.
    static func append(_ new: [Block], to blocks: inout [Block]) {
        var new = new
        if case .paragraph(let last)? = blocks.last, case .paragraph(let first)? = new.first,
           !endsLikeASentence(last, allowColon: true), first.first?.isLowercase == true {
            blocks[blocks.count - 1] = .paragraph(join([last, first]))
            new.removeFirst()
        }
        blocks.append(contentsOf: new)
    }

    // MARK: Markdown

    static func markdown(_ blocks: [Block]) -> String {
        var out = ""
        var previousWasItem = false
        var previousOrdered = false
        for block in blocks {
            switch block {
            case .heading(let level, let text):
                out += (out.isEmpty ? "" : "\n\n") + String(repeating: "#", count: level) + " " + text
                previousWasItem = false
            case .paragraph(let text):
                out += (out.isEmpty ? "" : "\n\n") + escapeLineStart(text)
                previousWasItem = false
            case .raw(let text):
                out += (out.isEmpty ? "" : "\n\n") + text
                previousWasItem = false
            case .item(let level, let marker, let text):
                let ordered = marker.last == "." || marker.last == ")"
                // A bullet list followed by a numbered one (or the reverse) is two lists.
                let separator = previousWasItem && (level > 0 || ordered == previousOrdered) ? "\n" : "\n\n"
                out += (out.isEmpty ? "" : separator) + String(repeating: "  ", count: level) + (ordered ? marker : "-") + " " + text
                previousWasItem = true
                if level == 0 { previousOrdered = ordered }
            }
        }
        return out
    }

    // MARK: Pieces

    /// A gap this many times the usual line pitch starts a new block.
    static let paragraphGap: CGFloat = 1.3
    static let maxHeadingLength = 150
    static let maxBoldHeadingLength = 80

    /// Not a stray glyph, and not right-to-left text: its fonts are set at sizes that say nothing
    /// about the hierarchy of the Latin body text.
    static func canBeHeading(_ text: String) -> Bool {
        var letters = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return false
            default: if CharacterSet.alphanumerics.contains(scalar) { letters += 1 }
            }
        }
        return letters >= 2
    }

    /// A bold line may be a heading when it doesn't end like a statement. A question mark is
    /// fine: questions are headings in books of questions and answers.
    private static func isHeadingLikeEnding(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return !".!…\"”’)".contains(last)
    }

    static func isLarge(_ size: CGFloat, body: CGFloat) -> Bool { size >= body * 1.15 && size - body >= 1.5 }

    private static func rounded(_ size: CGFloat) -> CGFloat { (size * 2).rounded() / 2 }

    private static func sizeHeadingLevel(of line: PDFLine, context: Context) -> Int? {
        guard isLarge(line.size, body: context.bodySize), line.text.count <= maxHeadingLength, canBeHeading(line.text),
              let index = context.headingSizes.firstIndex(where: { abs($0 - rounded(line.size)) < 1 }) else { return nil }
        return index + 1
    }

    /// Lines whose y is in the top or bottom 12% of the page.
    private static func inMargin(_ line: PDFLine, pageHeight: CGFloat) -> Bool {
        line.y > pageHeight * 0.88 || line.y < pageHeight * 0.12
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"\d+"#, with: "#", options: .regularExpression)
    }

    /// Dot leaders of a table of contents ("Chapter 1 ......... 21") and the page number after
    /// them. A line that is only leaders goes away; a leader followed by a page number too.
    static func removingLeader(_ text: String) -> String {
        // Leader dots come in a row (".......") or spaced out (". . . ."), at the start of a
        // contents entry as well as before its page number.
        let leader = #"(?:\s*[.\u2024\u2025\u2026\u00B7_]){4,}"#
        var t = text
        var hadLeader = false
        if t.range(of: #"^"# + leader, options: .regularExpression) != nil {
            hadLeader = true
            t = t.replacingOccurrences(of: #"^"# + leader + #"\s*"#, with: "", options: .regularExpression)
        }
        if t.range(of: leader, options: .regularExpression) != nil { hadLeader = true }
        t = t.replacingOccurrences(of: leader + #"\s*\d{1,4}(?=\s|$)"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: leader, with: " ", options: .regularExpression)
        // ".....What documents are required aboard the aircraft. 23": the leaders were at the
        // start, the page number is a piece of its own at the right, put back on the line.
        if hadLeader {
            t = t.replacingOccurrences(of: #"\s+\d{1,4}\s*$"#, with: "", options: .regularExpression)
        }
        t = t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Starts with a section or list label: "A.", "(a)", "(iii)", "2.1".
    static func startsWithALabel(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespaces)
            .range(of: #"^([A-Z]\.\s|\([a-z0-9]{1,4}\)\s|\d+(\.\d+)+\.?\s)"#, options: .regularExpression) != nil
    }

    private static func endsWithANumber(_ text: String) -> Bool {
        text.range(of: #"\s\d{1,4}\s*$"#, options: .regularExpression) != nil
    }

    static func isPageNumber(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        for pattern in [#"^\d{1,5}$"#, #"^page\s+\d+(\s+of\s+\d+)?$"#, #"^\d+\s+of\s+\d+$"#, #"^[-–—]\s*\d+\s*[-–—]$"#] {
            if t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        }
        return false
    }

    private static func parseMarker(_ text: String) -> (marker: String, text: String)? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if let m = t.range(of: #"^[•◦▪▫‣●○■□·∙*–—-]\s+(?=\S)"#, options: .regularExpression) {
            return ("-", String(t[m.upperBound...]))
        }
        if let m = t.range(of: #"^\d{1,3}[.)]\s+(?=\S)"#, options: .regularExpression) {
            let marker = t[..<m.upperBound].trimmingCharacters(in: .whitespaces)
            return (marker, String(t[m.upperBound...]))
        }
        return nil
    }

    private static func itemLevel(for line: PDFLine, items xs: [CGFloat]) -> Int {
        var distinct: [CGFloat] = []
        for x in xs.sorted() where distinct.last.map({ x - $0 > 6 }) ?? true { distinct.append(x) }
        return min(distinct.lastIndex { line.x - $0 >= -6 } ?? 0, 3)
    }

    private static func startsNewParagraph(after last: PDFLine, line: PDFLine, gap: CGFloat, pitch: CGFloat,
                                           leftMargin: CGFloat, rightMargin: CGFloat, body: CGFloat) -> Bool {
        if gap > pitch * Self.paragraphGap || gap < 0 { return true }
        if line.x - leftMargin >= body * 0.9, last.x - leftMargin < body * 0.9 { return true }
        let shortLast = last.maxX < rightMargin - body * 3
        if shortLast, endsLikeASentence(last.text, allowColon: true) { return true }
        return false
    }

    private static func endsLikeASentence(_ text: String, allowColon: Bool) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return false }
        return ".!?…\"”’)".contains(last) || (allowColon && last == ":")
    }

    /// The usual distance between a body line and the next.
    private static func linePitch(_ lines: [PDFLine], body: CGFloat) -> CGFloat {
        var deltas: [CGFloat] = []
        for (a, b) in zip(lines, lines.dropFirst()) where abs(a.size - b.size) < 0.75 {
            let d = a.y - b.y
            if d > 0, d < max(a.size, 1) * 2.2 { deltas.append(d) }
        }
        guard !deltas.isEmpty else { return body * 1.3 }
        deltas.sort()
        // The lower quartile: lines of one paragraph are the common case, and paragraph gaps
        // would pull a median up. Leading is rarely more than 1.4 times the size.
        return min(deltas[deltas.count / 4], body * 1.4)
    }

    private static func mode(_ values: [CGFloat]) -> CGFloat? {
        var counts: [CGFloat: Int] = [:]
        for v in values { counts[v, default: 0] += 1 }
        return counts.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
    }

    /// Wrapped lines become one line of text; a word broken with a hyphen at a line end is
    /// rejoined only when the next line goes on in lowercase.
    static func join(_ lines: [String]) -> String {
        var out = ""
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"[ \t\u{00A0}]{2,}"#, with: " ", options: .regularExpression)
            guard !line.isEmpty else { continue }
            if out.isEmpty { out = line; continue }
            if out.hasSuffix("-"), out.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                out.removeLast()
                out += line
            } else if out.hasSuffix("\u{00AD}") {
                out.removeLast()
                out += line
            } else {
                out += " " + line
            }
        }
        return out
    }

    /// Text that starts like Markdown would otherwise turn into a heading, quote, list or rule.
    private static func escapeLineStart(_ text: String) -> String {
        if text.range(of: #"^(#{1,6}\s|[>+*-]\s|[-*_]{3,}\s*$)"#, options: .regularExpression) != nil { return "\\" + text }
        if let m = text.range(of: #"^\d+(?=[.)]\s)"#, options: .regularExpression) {
            return String(text[..<m.upperBound]) + "\\" + String(text[m.upperBound...])
        }
        return text
    }
}
