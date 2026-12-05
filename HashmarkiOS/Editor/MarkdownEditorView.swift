import UIKit

/// The Markdown source editor: plain text in the Mac editor's font (SF Mono), highlighted by the
/// Mac editor's highlighter, with Bold (⌘B) and Italic (⌘I) writing Markdown.
final class MarkdownEditorView: UITextView {
    let highlighter: MarkdownHighlighter
    /// The text view's storage (it holds the layout manager; a text view doesn't keep one it was given).
    private let storage = NSTextStorage()
    /// The size the Mac editor's 14-point text looks on a Mac, here: scaled with Dynamic Type.
    static let baseFontSize: CGFloat = 15
    /// About 80 columns: on a wide pane the text is centered rather than running edge to edge.
    static let readableWidth: CGFloat = 720

    static func editorFont(for traits: UITraitCollection? = nil) -> UIFont {
        let mono = UIFont.monospacedSystemFont(ofSize: baseFontSize, weight: .regular)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: mono, compatibleWith: traits)
    }

    init() {
        let font = Self.editorFont()
        highlighter = MarkdownHighlighter(font: font)
        // TextKit 1, as on the Mac: the highlighter restyles the text in place on each edit.
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        textStorage.delegate = highlighter

        self.font = font
        typingAttributes = [.font: font, .foregroundColor: MarkdownHighlighter.textColor]
        backgroundColor = DocumentTheme.background
        textColor = MarkdownHighlighter.textColor
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        textContainer.lineFragmentPadding = 0
        // As in the Mac editor: Markdown punctuation stays as typed.
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        autocapitalizationType = .sentences
        spellCheckingType = .yes
        dataDetectorTypes = []
        allowsEditingTextAttributes = false
        adjustsFontForContentSizeCategory = true
        accessibilityIdentifier = "editor.text"
        accessibilityLabel = L10n.text("Markdown")

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: MarkdownEditorView, _) in
            self.updateFont()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Puts a document's text in the editor, highlighted, with nothing to undo.
    func load(_ text: String) {
        highlighter.suspended = true
        self.text = text
        highlighter.suspended = false
        highlighter.highlightAll(textStorage)
        undoManager?.removeAllActions()
    }

    private func updateFont() {
        let font = Self.editorFont(for: traitCollection)
        guard font != highlighter.baseFont else { return }
        highlighter.baseFont = font
        self.font = font
        typingAttributes = [.font: font, .foregroundColor: MarkdownHighlighter.textColor]
        highlighter.highlightAll(textStorage)
    }

    /// Comfortable margins: at least 16 points (24 on a wide pane) plus the safe area at the sides
    /// (a phone in landscape), and on a wide pane a readable column, centered.
    func updateInsets() {
        let minimum: CGFloat = bounds.width >= 500 ? 24 : 16
        let left = safeAreaInsets.left, right = safeAreaInsets.right
        let usable = bounds.width - left - right
        let side = max(minimum, (usable - Self.readableWidth) / 2)
        let insets = UIEdgeInsets(top: 12, left: left + side, bottom: 24, right: right + side)
        if textContainerInset != insets { textContainerInset = insets }
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        updateInsets()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateInsets()
    }

    // MARK: Position

    /// The source line at the top of the view, with the fraction of it scrolled past (1-based:
    /// 1.0 is the top of the first line). The preview beside the editor follows it.
    func topSourceLine() -> Double {
        let storage = textStorage
        guard storage.length > 0 else { return 1 }
        let y = contentOffset.y + adjustedContentInset.top - textContainerInset.top
        guard y > 0 else { return 1 }
        let glyph = layoutManager.glyphIndex(for: CGPoint(x: 0, y: y), in: textContainer)
        let character = min(layoutManager.characterIndexForGlyph(at: glyph), storage.length - 1)
        let ns = storage.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: character, length: 0))
        let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let fraction = rect.height > 0 ? min(1, max(0, (y - rect.minY) / rect.height)) : 0
        return Double(highlighter.lineNumber(at: paragraph.location, in: ns)) + fraction
    }

    /// Whether the view is scrolled to the end of the text (the preview then shows its end too).
    var isScrolledToBottom: Bool {
        contentOffset.y + bounds.height - adjustedContentInset.bottom >= contentSize.height - 2
    }

    // MARK: Formatting

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(toggleBoldface(_:)) || action == #selector(toggleItalics(_:)) { return isEditable }
        if action == #selector(toggleUnderline(_:)) { return false } // Markdown has no underline
        return super.canPerformAction(action, withSender: sender)
    }

    /// ⌘B, and Bold in the menu bar and the edit menu: `**text**`.
    override func toggleBoldface(_ sender: Any?) {
        applyWrap(prefix: "**", suffix: "**", placeholder: L10n.text("bold text"))
    }

    /// ⌘I, and Italic in the menu bar and the edit menu: `_text_` (as the Mac editor writes it).
    override func toggleItalics(_ sender: Any?) {
        applyWrap(prefix: "_", suffix: "_", placeholder: L10n.text("italic text"))
    }

    /// For a hardware keyboard on iPhone, where there's no menu bar to carry the shortcuts.
    override var keyCommands: [UIKeyCommand]? {
        let bold = UIKeyCommand(title: L10n.text("Bold"), action: #selector(toggleBoldface(_:)), input: "b", modifierFlags: .command)
        let italic = UIKeyCommand(title: L10n.text("Italic"), action: #selector(toggleItalics(_:)), input: "i", modifierFlags: .command)
        return (super.keyCommands ?? []) + [bold, italic]
    }

    private func applyWrap(prefix: String, suffix: String, placeholder: String) {
        let edit = MarkdownFormatting.toggleWrap(in: textStorage.string as NSString, selection: selectedRange,
                                                 prefix: prefix, suffix: suffix, placeholder: placeholder)
        // Through UITextInput, so the change is undoable like typing, and the delegate hears it.
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end) else { return }
        replace(range, withText: edit.replacement)
        selectedRange = edit.selection
    }
}

/// Markdown formatting as text edits (the Mac editor's rules), separate from the view for tests.
enum MarkdownFormatting {
    struct Edit: Equatable {
        var range: NSRange
        var replacement: String
        var selection: NSRange
    }

    /// Wraps the selection in `prefix` and `suffix`, or unwraps it if it's already wrapped (markers
    /// just outside the selection, or the selection's own first and last characters). An empty
    /// selection gets `placeholder`, selected, to type over.
    static func toggleWrap(in text: NSString, selection range: NSRange, prefix: String, suffix: String, placeholder: String) -> Edit {
        let selected = text.substring(with: range)
        let pl = (prefix as NSString).length, sl = (suffix as NSString).length
        if range.location >= pl, NSMaxRange(range) + sl <= text.length,
           text.substring(with: NSRange(location: range.location - pl, length: pl)) == prefix,
           text.substring(with: NSRange(location: NSMaxRange(range), length: sl)) == suffix {
            let outer = NSRange(location: range.location - pl, length: range.length + pl + sl)
            return Edit(range: outer, replacement: selected, selection: NSRange(location: outer.location, length: range.length))
        }
        let length = (selected as NSString).length
        if !selected.isEmpty, length >= pl + sl, selected.hasPrefix(prefix), selected.hasSuffix(suffix) {
            let inner = (selected as NSString).substring(with: NSRange(location: pl, length: length - pl - sl))
            return Edit(range: range, replacement: inner, selection: NSRange(location: range.location, length: (inner as NSString).length))
        }
        let body = selected.isEmpty ? placeholder : selected
        return Edit(range: range, replacement: prefix + body + suffix,
                    selection: NSRange(location: range.location + pl, length: (body as NSString).length))
    }
}
