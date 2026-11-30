import AppKit
import HashmarkCore

/// Styles markdown source for Live mode: rich formatting in a single editable pane.
///
/// The text is never changed. Syntax characters (`#`, `**`, `[`…`](url)`, list and
/// task markers…) are hidden with attributes, except on the line(s) being edited,
/// where they're shown dimmed so you can edit them. Checkboxes, bullets, rules,
/// quote bars and local images are drawn by `LiveLayoutManager`.
struct LiveStyler {
    var bodyFont: NSFont
    var monoFont: NSFont
    var documentDirectory: URL?
    var maxImageWidth: CGFloat = 600

    static let attributeKeys: [NSAttributedString.Key] = [.mdrHidden, .mdrDecoration, .mdrBlock]

    private static func re(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: [])
    }
    private static let heading = re(#"^( {0,3}#{1,6})([ \t]+|$)"#)
    private static let setextUnderline = re(#"^ {0,3}(=+|-+)[ \t]*$"#)
    private static let quote = re(#"^(?:[ \t]{0,3}>[ \t]?)+"#)
    private static let listItem = re(#"^([ \t]*)([-+*]|\d{1,9}[.)])([ \t]+)(\[[ xX]\](?:[ \t]+|$))?"#)
    private static let rule = re(#"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
    private static let imageLine = re(#"^[ \t]*!\[([^\]\n]*)\]\(<?([^)>\s]+)>?(?:[ \t]+"[^"]*")?\)[ \t]*$"#)
    private static let code = re(#"(`+)(?!`)(.+?)(?<!`)\1(?!`)"#)
    private static let bold = re(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italic = re(#"(?<![*_\w\\])([*_])(?=\S)(.+?)(?<=\S)\1(?![*_\w])"#)
    private static let strike = re(#"~~(?=\S)(.+?)(?<=\S)~~"#)
    private static let link = re(#"(?<!!)\[([^\]\n]+)\]\(([^)\n]*)\)"#)
    private static let inlineImage = re(#"!\[[^\]\n]*\]\([^)\n]*\)"#)
    private static let autolink = re(#"<https?://[^>\s]+>|https?://[^\s<>()]+"#)

    static let headingScale: [CGFloat] = [1.85, 1.5, 1.28, 1.12, 1.04, 1.0]

    private var bodyParagraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.2
        return style
    }

    /// Restyles every line touching `range`. `reveal` is the range being edited.
    func style(_ storage: NSTextStorage, in range: NSRange, reveal: NSRange?, codeBlocks: CodeBlockIndex, lineIndex: LineIndex? = nil) {
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let full = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length))))
        for key in Self.attributeKeys { storage.removeAttribute(key, range: full) }
        storage.removeAttribute(.backgroundColor, range: full)
        storage.removeAttribute(.strikethroughStyle, range: full)
        storage.removeAttribute(.underlineStyle, range: full)
        storage.removeAttribute(.obliqueness, range: full)
        storage.addAttributes([.font: bodyFont, .foregroundColor: NSColor.textColor, .paragraphStyle: bodyParagraph], range: full)

        var lines: [(content: NSRange, enclosing: NSRange)] = []
        ns.enumerateSubstrings(in: full, options: [.byLines, .substringNotRequired]) { _, content, enclosing, _ in
            lines.append((content, enclosing))
        }
        var lineNumber: Int
        if let lineIndex, lineIndex.textLength == ns.length {
            lineNumber = lineIndex.lineNumber(at: full.location)
        } else {
            lineNumber = TaskListEditor.lineNumber(atUTF16Offset: full.location, in: ns)
        }
        for (index, line) in lines.enumerated() {
            defer { lineNumber += 1 }
            let revealed = reveal.map { r in
                NSIntersectionRange(r, line.enclosing).length > 0 || NSLocationInRange(r.location, line.enclosing)
                    || (r.location == NSMaxRange(line.content) && r.location <= NSMaxRange(line.enclosing))
            } ?? false
            if codeBlocks.intersects(line.enclosing) || codeBlocks.contains(line.content.location) {
                styleCode(storage, line: line.enclosing, text: ns.substring(with: line.content))
                continue
            }
            let text = ns.substring(with: line.content)
            let next = index + 1 < lines.count ? ns.substring(with: lines[index + 1].content) : nil
            styleLine(storage, text: text, at: line.content.location, enclosing: line.enclosing,
                      revealed: revealed, lineNumber: lineNumber, nextLine: next,
                      previousLine: index > 0 ? ns.substring(with: lines[index - 1].content) : nil)
        }
    }

    // MARK: Blocks

    private func styleCode(_ storage: NSTextStorage, line: NSRange, text: String) {
        storage.addAttributes([.font: monoFont, .mdrBlock: LiveBlock.code.rawValue,
                               .paragraphStyle: NSParagraphStyle.default], range: line)
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("```") || text.trimmingCharacters(in: .whitespaces).hasPrefix("~~~") {
            storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: line)
        }
    }

    private func styleLine(_ storage: NSTextStorage, text: String, at start: Int, enclosing: NSRange,
                           revealed: Bool, lineNumber: Int, nextLine: String?, previousLine: String?) {
        let length = (text as NSString).length
        let whole = NSRange(location: 0, length: length)
        func abs(_ r: NSRange) -> NSRange { NSRange(location: start + r.location, length: r.length) }
        func hide(_ r: NSRange) {
            guard r.length > 0 else { return }
            if revealed {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: abs(r))
            } else {
                storage.addAttribute(.mdrHidden, value: true, range: abs(r))
            }
        }
        func decorate(_ r: NSRange, _ decoration: LiveDecoration) {
            guard r.length > 0 else { return }
            if revealed {
                storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: abs(r))
                return
            }
            storage.addAttribute(.mdrDecoration, value: decoration, range: NSRange(location: start + r.location, length: 1))
            if r.length > 1 {
                storage.addAttribute(.mdrHidden, value: true, range: NSRange(location: start + r.location + 1, length: r.length - 1))
            }
        }

        // Setext underline belonging to the previous line's heading.
        if let previousLine, !previousLine.trimmingCharacters(in: .whitespaces).isEmpty,
           Self.listItem.firstMatch(in: previousLine, range: NSRange(location: 0, length: (previousLine as NSString).length)) == nil,
           Self.setextUnderline.firstMatch(in: text, range: whole) != nil {
            hide(whole)
            return
        }
        if Self.rule.firstMatch(in: text, range: whole) != nil {
            decorate(whole, LiveDecoration(.rule, width: 1))
            return
        }

        var font = bodyFont
        var contentStart = 0
        let paragraph = NSMutableParagraphStyle()
        paragraph.setParagraphStyle(bodyParagraph)

        // Headings (ATX, or setext when the next line underlines this one).
        var level = 0
        if let match = Self.heading.firstMatch(in: text, range: whole) {
            level = match.range(at: 1).length - (text.prefix(while: { $0 == " " }).count)
            hide(NSRange(location: 0, length: NSMaxRange(match.range)))
            contentStart = NSMaxRange(match.range)
        } else if let nextLine, !text.trimmingCharacters(in: .whitespaces).isEmpty,
                  Self.listItem.firstMatch(in: text, range: whole) == nil,
                  let underline = Self.setextUnderline.firstMatch(in: nextLine, range: NSRange(location: 0, length: (nextLine as NSString).length)) {
            level = (nextLine as NSString).substring(with: underline.range(at: 1)).hasPrefix("=") ? 1 : 2
        }
        if level > 0 {
            let size = bodyFont.pointSize * Self.headingScale[min(level, 6) - 1]
            font = NSFontManager.shared.convert(NSFont.systemFont(ofSize: size, weight: .bold), toSize: size)
            paragraph.paragraphSpacingBefore = level <= 2 ? 10 : 6
            storage.addAttribute(.font, value: font, range: abs(NSRange(location: contentStart, length: length - contentStart)))
        }

        // Block quotes.
        if level == 0, let match = Self.quote.firstMatch(in: text, range: whole) {
            hide(match.range)
            contentStart = NSMaxRange(match.range)
            storage.addAttribute(.mdrBlock, value: LiveBlock.quote.rawValue, range: enclosing)
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                 range: abs(NSRange(location: contentStart, length: length - contentStart)))
            paragraph.firstLineHeadIndent = 16
            paragraph.headIndent = 16
        }

        // Lists and task lists.
        let rest = NSRange(location: contentStart, length: length - contentStart)
        if level == 0, let match = Self.listItem.firstMatch(in: text, range: rest) {
            let marker = match.range(at: 2)
            let indentWidth = CGFloat(match.range(at: 1).length) * (" " as NSString).size(withAttributes: [.font: bodyFont]).width
            paragraph.headIndent = paragraph.headIndent + indentWidth + bodyFont.pointSize * 1.6
            let markerText = (text as NSString).substring(with: marker)
            if match.range(at: 4).location != NSNotFound {
                let box = match.range(at: 4)
                let checked = (text as NSString).substring(with: box).lowercased().hasPrefix("[x")
                // "- [ ]" becomes one checkbox; the following space stays.
                let replaced = NSRange(location: marker.location, length: box.location + 3 - marker.location)
                decorate(replaced, LiveDecoration(.checkbox(checked: checked, line: lineNumber), width: bodyFont.pointSize * 1.25))
                if checked {
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                         range: abs(NSRange(location: NSMaxRange(box), length: length - NSMaxRange(box))))
                }
            } else if "-+*".contains(markerText) {
                decorate(marker, LiveDecoration(.bullet, width: bodyFont.pointSize * 0.7))
            } else {
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: abs(marker))
            }
        }

        // A line that is only a local image shows the image.
        if level == 0, !revealed, let match = Self.imageLine.firstMatch(in: text, range: whole),
           let (url, image) = loadImage((text as NSString).substring(with: match.range(at: 2))) {
            let scale = min(1, maxImageWidth / max(image.size.width, 1), 360 / max(image.size.height, 1))
            let size = NSSize(width: max(8, image.size.width * scale), height: max(8, image.size.height * scale))
            paragraph.minimumLineHeight = size.height + 8
            paragraph.maximumLineHeight = size.height + 8
            decorate(whole, LiveDecoration(.image(url), width: size.width, image: image))
            storage.addAttribute(.paragraphStyle, value: paragraph, range: enclosing)
            return
        }

        storage.addAttribute(.paragraphStyle, value: paragraph, range: enclosing)
        if text.hasPrefix("|") {
            storage.addAttribute(.font, value: monoFont, range: abs(whole))
            return
        }
        styleInline(storage, text: text, range: rest, start: start, font: font, revealed: revealed, hide: hide)
    }

    // MARK: Inline

    private func styleInline(_ storage: NSTextStorage, text: String, range: NSRange, start: Int, font: NSFont,
                             revealed: Bool, hide: (NSRange) -> Void) {
        guard range.length > 0 else { return }
        func abs(_ r: NSRange) -> NSRange { NSRange(location: start + r.location, length: r.length) }
        var protected: [NSRange] = []
        func isFree(_ r: NSRange) -> Bool { !protected.contains { NSIntersectionRange($0, r).length > 0 } }

        Self.code.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match else { return }
            let ticks = match.range(at: 1).length
            let inner = NSRange(location: match.range.location + ticks, length: match.range.length - 2 * ticks)
            hide(NSRange(location: match.range.location, length: ticks))
            hide(NSRange(location: NSMaxRange(inner), length: ticks))
            storage.addAttributes([.font: NSFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: .regular),
                                   .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.15),
                                   .foregroundColor: NSColor.systemPink], range: abs(inner))
            protected.append(match.range)
        }
        Self.inlineImage.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, isFree(match.range) else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.systemTeal, range: abs(match.range))
            protected.append(match.range)
        }
        Self.link.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, isFree(match.range) else { return }
            let label = match.range(at: 1)
            hide(NSRange(location: match.range.location, length: 1))
            hide(NSRange(location: NSMaxRange(label), length: NSMaxRange(match.range) - NSMaxRange(label)))
            storage.addAttributes([.foregroundColor: NSColor.linkColor,
                                   .underlineStyle: NSUnderlineStyle.single.rawValue], range: abs(label))
        }
        Self.autolink.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, isFree(match.range) else { return }
            storage.addAttribute(.foregroundColor, value: NSColor.linkColor, range: abs(match.range))
        }
        for (regex, trait) in [(Self.bold, NSFontTraitMask.boldFontMask), (Self.italic, .italicFontMask)] {
            regex.enumerateMatches(in: text, range: range) { match, _, _ in
                guard let match, isFree(match.range) else { return }
                let markers = match.range(at: 1).length
                let inner = NSRange(location: match.range.location + markers, length: match.range.length - 2 * markers)
                hide(NSRange(location: match.range.location, length: markers))
                hide(NSRange(location: NSMaxRange(inner), length: markers))
                storage.enumerateAttribute(.font, in: abs(inner)) { value, sub, _ in
                    let current = (value as? NSFont) ?? font
                    storage.addAttribute(.font, value: NSFontManager.shared.convert(current, toHaveTrait: trait), range: sub)
                }
            }
        }
        Self.strike.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, isFree(match.range) else { return }
            hide(NSRange(location: match.range.location, length: 2))
            hide(NSRange(location: NSMaxRange(match.range) - 2, length: 2))
            storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                   .foregroundColor: NSColor.secondaryLabelColor],
                                  range: abs(NSRange(location: match.range.location + 2, length: match.range.length - 4)))
        }
    }

    // MARK: Images

    private static let imageCache = NSCache<NSURL, NSImage>()

    /// Local images only (relative to the document); Live mode never touches the network.
    private func loadImage(_ path: String) -> (URL, NSImage)? {
        guard let directory = documentDirectory, HTMLSanitizer.scheme(of: path) == nil,
              !path.hasPrefix("/"), !path.hasPrefix("#"),
              let decoded = path.removingPercentEncoding else { return nil }
        let url = directory.appendingPathComponent(decoded).standardizedFileURL
        guard PreviewSchemeHandler.imageExtensions.contains(url.pathExtension.lowercased()),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= PreviewSchemeHandler.maxImageBytes else { return nil }
        if let cached = Self.imageCache.object(forKey: url as NSURL) { return (url, cached) }
        guard let image = NSImage(contentsOf: url), image.size.width > 0 else { return nil }
        Self.imageCache.setObject(image, forKey: url as NSURL)
        return (url, image)
    }
}
