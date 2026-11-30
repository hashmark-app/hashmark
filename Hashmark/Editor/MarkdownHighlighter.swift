import AppKit
import HashmarkCore

/// Lightweight regex-based syntax highlighting for the markdown source editor.
final class MarkdownHighlighter: NSObject, NSTextStorageDelegate {
    var baseFont: NSFont {
        didSet { boldFont = Self.bold(baseFont) }
    }
    private var boldFont: NSFont
    private var isHighlighting = false

    /// Live mode styling (nil in the plain source editor).
    var live: LiveStyler?
    /// The range being edited; Live mode shows markdown syntax there.
    private(set) var reveal: NSRange?

    init(font: NSFont) {
        baseFont = font
        boldFont = Self.bold(font)
    }

    private static func bold(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    }

    private struct Rule {
        let regex: NSRegularExpression
        let group: Int
        let attributes: (MarkdownHighlighter) -> [NSAttributedString.Key: Any]
    }

    private static func re(_ pattern: String, _ options: NSRegularExpression.Options = [.anchorsMatchLines]) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static let headingColor = NSColor.systemBlue
    private static let markupColor = NSColor.secondaryLabelColor
    private static let codeColor = NSColor.systemPink
    private static let linkColor = NSColor.systemTeal
    private static let quoteColor = NSColor.systemGreen
    private static let listColor = NSColor.systemOrange

    private static let rules: [Rule] = [
        Rule(regex: re(#"^[ \t]{0,3}#{1,6}[ \t].*$"#), group: 0) { [$0.fontKey: $0.boldFont, .foregroundColor: headingColor] },
        Rule(regex: re(#"^.+\n[ \t]{0,3}(=+|-+)[ \t]*$"#), group: 0) { [$0.fontKey: $0.boldFont, .foregroundColor: headingColor] },
        Rule(regex: re(#"^[ \t]*>.*$"#), group: 0) { _ in [.foregroundColor: quoteColor] },
        Rule(regex: re(#"^[ \t]*(?:[-+*]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t])?"#), group: 0) { _ in [.foregroundColor: listColor] },
        Rule(regex: re(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#), group: 0) { [$0.fontKey: $0.boldFont] },
        Rule(regex: re(#"(?<![*_\w])([*_])(?=\S)(.+?)(?<=\S)\1(?![*_\w])"#), group: 0) { _ in [.obliqueness: 0.15] },
        Rule(regex: re(#"~~(?=\S)(.+?)(?<=\S)~~"#), group: 0) { _ in [.strikethroughStyle: NSUnderlineStyle.single.rawValue] },
        Rule(regex: re(#"!?\[[^\]\n]*\]\([^)\n]*\)"#), group: 0) { _ in [.foregroundColor: linkColor] },
        Rule(regex: re(#"<https?://[^>\s]+>|https?://[^\s<>()]+"#), group: 0) { _ in [.foregroundColor: linkColor] },
        Rule(regex: re(#"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#), group: 0) { _ in [.foregroundColor: codeColor] },
        Rule(regex: re(#"^[ \t]{0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#), group: 0) { _ in [.foregroundColor: markupColor] },
        Rule(regex: re(#"</?[A-Za-z][^>\n]*>"#), group: 0) { _ in [.foregroundColor: markupColor] },
    ]
    private static let fence = re(#"^[ \t]{0,3}(`{3,}|~{3,})"#)

    private var fontKey: NSAttributedString.Key { .font }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters), !isHighlighting else { return }
        // Full-document pass keeps multi-line constructs (fences) correct; it is
        // fast for typical documents. Very large files get paragraph-local updates.
        if textStorage.length < 300_000 {
            highlight(textStorage, in: NSRange(location: 0, length: textStorage.length))
        } else {
            let range = (textStorage.string as NSString).paragraphRange(for: editedRange)
            highlight(textStorage, in: range)
        }
    }

    func highlightAll(_ textStorage: NSTextStorage) {
        textStorage.beginEditing()
        highlight(textStorage, in: NSRange(location: 0, length: textStorage.length))
        textStorage.endEditing()
    }

    /// Live mode: the caret moved, so show syntax on the new line and hide it on the old one.
    func updateReveal(_ storage: NSTextStorage, to newReveal: NSRange?) {
        guard let live else { reveal = newReveal; return }
        let old = reveal
        reveal = newReveal
        let ns = storage.string as NSString
        func lines(_ r: NSRange?) -> NSRange? {
            guard let r, r.location <= ns.length else { return nil }
            return ns.lineRange(for: NSRange(location: r.location, length: min(r.length, ns.length - r.location)))
        }
        guard lines(old) != lines(newReveal) else { return }
        let codeRanges = fencedCodeRanges(in: ns)
        isHighlighting = true
        storage.beginEditing()
        for range in [lines(old), lines(newReveal)].compactMap({ $0 }) {
            live.style(storage, in: range, reveal: newReveal, codeBlocks: codeRanges)
        }
        storage.endEditing()
        isHighlighting = false
    }

    private func highlight(_ storage: NSTextStorage, in range: NSRange) {
        isHighlighting = true
        defer { isHighlighting = false }
        if let live {
            live.style(storage, in: range, reveal: reveal, codeBlocks: fencedCodeRanges(in: storage.string as NSString))
            return
        }
        let string = storage.string
        storage.setAttributes([.font: baseFont, .foregroundColor: NSColor.textColor], range: range)

        let codeRanges = fencedCodeRanges(in: string as NSString)
        for rule in Self.rules {
            rule.regex.enumerateMatches(in: string, range: range) { match, _, _ in
                guard let match else { return }
                let r = match.range(at: rule.group)
                guard r.location != NSNotFound, !codeRanges.contains(where: { NSIntersectionRange($0, r).length > 0 }) else { return }
                storage.addAttributes(rule.attributes(self), range: r)
            }
        }
        for code in codeRanges {
            let r = NSIntersectionRange(code, range)
            if r.length > 0 {
                storage.addAttributes([.foregroundColor: Self.codeColor, .font: baseFont], range: r)
            }
        }
    }

    /// Ranges of fenced code blocks (``` or ~~~), including fences.
    private func fencedCodeRanges(in text: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var openStart: Int?
        var openFence = ""
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: [.byLines, .substringNotRequired]) { _, lineRange, enclosingRange, _ in
            let line = text.substring(with: lineRange)
            if let match = Self.fence.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let marker = (line as NSString).substring(with: match.range(at: 1))
                if let start = openStart {
                    if marker.first == openFence.first, marker.count >= openFence.count,
                       line.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == marker.first }) {
                        ranges.append(NSRange(location: start, length: NSMaxRange(enclosingRange) - start))
                        openStart = nil
                    }
                } else {
                    openStart = lineRange.location
                    openFence = marker
                }
            }
        }
        if let start = openStart {
            ranges.append(NSRange(location: start, length: text.length - start))
        }
        return ranges
    }
}
