import AppKit
import HashmarkCore

extension NSAttributedString.Key {
    /// Characters drawn as nothing (Live mode hides markdown syntax).
    static let mdrHidden = NSAttributedString.Key("MDRHidden")
    /// The first character of a run that is drawn as a decoration (checkbox, bullet,
    /// rule, image) of the given width; the rest of the run carries `mdrHidden`.
    static let mdrDecoration = NSAttributedString.Key("MDRDecoration")
    /// Paragraph-level background decoration (quote bar, code block).
    static let mdrBlock = NSAttributedString.Key("MDRBlock")
}

/// A decoration drawn in place of hidden markdown syntax.
final class LiveDecoration: NSObject {
    enum Kind: Hashable {
        case bullet
        case checkbox(checked: Bool, line: Int)
        case rule
        case image(URL)
    }
    let kind: Kind
    let width: CGFloat
    let image: NSImage?

    init(_ kind: Kind, width: CGFloat, image: NSImage? = nil) {
        self.kind = kind
        self.width = width
        self.image = image
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? LiveDecoration else { return false }
        return other.kind == kind && other.width == width
    }

    // Must distinguish decorations that aren't equal: AppKit interns attribute dictionaries in a
    // hash table, and hashing only the width (every checkbox the same, each with its own line)
    // made styling a large document in Live mode quadratic (seconds per 64 KB at 10 MB).
    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(kind)
        hasher.combine(width)
        return hasher.finalize()
    }
}

enum LiveBlock: Int {
    case quote = 1, code = 2
}

/// Layout manager that hides characters marked `mdrHidden` and draws decorations.
/// Attributes are only applied in Live mode, so in other modes it behaves exactly
/// like `NSLayoutManager`.
final class LiveLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: Glyph generation

    /// Live mode is on (set by the window): only then can the text have hidden characters or
    /// decorations. Outside it, glyph generation is left entirely to AppKit.
    var isLive = false

    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes charIndexes: UnsafePointer<Int>, font aFont: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard isLive, let storage = textStorage, storage.length > 0 else { return 0 }
        // The two attributes are read once per run of each, not as a whole attribute
        // dictionary for every glyph (that bridging cost up to 34 ms when a window opened).
        var modified: [NSLayoutManager.GlyphProperty]?
        var decorationRun = NSRange(location: 0, length: 0), hiddenRun = NSRange(location: 0, length: 0)
        var decorated = false, hidden = false
        for i in 0..<glyphRange.length {
            let index = charIndexes[i]
            guard index < storage.length else { continue }
            if !NSLocationInRange(index, decorationRun) {
                decorated = storage.attribute(.mdrDecoration, at: index, effectiveRange: &decorationRun) != nil
            }
            if !NSLocationInRange(index, hiddenRun) {
                hidden = storage.attribute(.mdrHidden, at: index, effectiveRange: &hiddenRun) != nil
            }
            let property: NSLayoutManager.GlyphProperty
            if decorated {
                property = .controlCharacter
            } else if hidden {
                property = .null
            } else {
                continue
            }
            if modified == nil { modified = Array(UnsafeBufferPointer(start: props, count: glyphRange.length)) }
            modified![i] = property
        }
        guard let modified else { return 0 }
        modified.withUnsafeBufferPointer { buffer in
            setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        if let storage = textStorage, charIndex < storage.length, storage.attribute(.mdrDecoration, at: charIndex, effectiveRange: nil) != nil {
            return .whitespace
        }
        return action
    }

    func layoutManager(_ layoutManager: NSLayoutManager, boundingBoxForControlGlyphAt glyphIndex: Int,
                       for textContainer: NSTextContainer, proposedLineFragment proposedRect: NSRect,
                       glyphPosition: NSPoint, characterIndex charIndex: Int) -> NSRect {
        guard let storage = textStorage, charIndex < storage.length,
              let decoration = storage.attribute(.mdrDecoration, at: charIndex, effectiveRange: nil) as? LiveDecoration else {
            return NSRect(x: glyphPosition.x, y: 0, width: 0, height: proposedRect.height)
        }
        var width = decoration.width
        if decoration.kind == .rule {
            width = max(1, proposedRect.maxX - glyphPosition.x - textContainer.lineFragmentPadding)
        }
        return NSRect(x: glyphPosition.x, y: 0, width: width, height: proposedRect.height)
    }

    // MARK: Drawing

    /// Rect (in text-container coordinates) of the decoration at `charIndex`.
    func decorationRect(atCharacter charIndex: Int) -> NSRect? {
        guard let container = textContainers.first else { return nil }
        let glyph = glyphIndexForCharacter(at: charIndex)
        guard glyph < numberOfGlyphs else { return nil }
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let box = boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        return NSRect(x: box.minX, y: line.minY, width: box.width, height: line.height)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.mdrBlock, in: chars) { value, range, _ in
            guard let raw = value as? Int, let block = LiveBlock(rawValue: raw) else { return }
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var union = NSRect.null
            enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, _, _ in union = union.union(rect) }
            guard !union.isNull else { return }
            union = union.offsetBy(dx: origin.x, dy: origin.y)
            let padding = container.lineFragmentPadding
            switch block {
            case .quote:
                NSColor.separatorColor.setFill()
                NSRect(x: union.minX + padding, y: union.minY, width: 3, height: union.height).fill()
            case .code:
                let rect = NSRect(x: union.minX + padding - 6, y: union.minY, width: union.width - 2 * padding + 12, height: union.height)
                NSColor.quaternaryLabelColor.withAlphaComponent(0.12).setFill()
                NSBezierPath(rect: rect).fill()
            }
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.mdrDecoration, in: chars) { value, range, _ in
            guard let decoration = value as? LiveDecoration,
                  let rect = decorationRect(atCharacter: range.location)?.offsetBy(dx: origin.x, dy: origin.y) else { return }
            let font = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? .systemFont(ofSize: 15)
            // Center on the text: baseline (from the top of the line, flipped) minus half the cap height.
            let baseline = rect.minY + location(forGlyphAt: glyphIndexForCharacter(at: range.location)).y
            let midY = baseline - font.capHeight / 2
            switch decoration.kind {
            case .bullet:
                NSColor.secondaryLabelColor.setFill()
                let size: CGFloat = max(5, font.pointSize * 0.36)
                NSBezierPath(ovalIn: NSRect(x: rect.minX + 2, y: midY - size / 2, width: size, height: size)).fill()
            case .checkbox(let checked, _):
                let size = min(font.pointSize * 0.95, rect.height - 2)
                let box = NSRect(x: rect.minX + 1, y: midY - size / 2, width: size, height: size)
                let path = NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3)
                if checked {
                    NSColor.controlAccentColor.setFill()
                    path.fill()
                    let check = NSBezierPath()
                    check.move(to: NSPoint(x: box.minX + size * 0.24, y: box.midY))
                    check.line(to: NSPoint(x: box.minX + size * 0.43, y: box.maxY - size * 0.25))
                    check.line(to: NSPoint(x: box.maxX - size * 0.22, y: box.minY + size * 0.27))
                    check.lineWidth = max(1.5, size * 0.13)
                    check.lineCapStyle = .round
                    check.lineJoinStyle = .round
                    NSColor.white.setStroke()
                    check.stroke()
                } else {
                    NSColor.textBackgroundColor.setFill()
                    path.fill()
                    NSColor.tertiaryLabelColor.setStroke()
                    path.lineWidth = 1.2
                    path.stroke()
                }
            case .rule:
                NSColor.separatorColor.setFill()
                NSRect(x: rect.minX, y: rect.midY - 1, width: rect.width, height: 2).fill()
            case .image:
                guard let image = decoration.image else { return }
                let height = rect.height - 8
                let width = min(decoration.width, height * image.size.width / max(image.size.height, 1))
                image.draw(in: NSRect(x: rect.minX, y: rect.minY + 4, width: width, height: height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }
}
