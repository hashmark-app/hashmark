import UIKit

/// The Markdown source editor: plain text in the Mac editor's font (SF Mono), highlighted by the
/// Mac editor's highlighter, with Bold (⌘B) and Italic (⌘I) writing Markdown.
final class MarkdownEditorView: UITextView {
    let highlighter: MarkdownHighlighter
    /// The text view's storage (it holds the layout manager; a text view doesn't keep one it was given).
    private let storage = NSTextStorage()
    /// The size the Mac editor's 14-point text looks on a Mac, here: scaled with Dynamic Type.
    static let baseFontSize: CGFloat = 15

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
        // As in the Mac editor, Markdown punctuation stays as typed. Misspellings are underlined.
        // On iPhone words are corrected as they're typed, as in Notes; on iPad they aren't, which
        // leaves the keyboard's shortcuts bar room for the formatting buttons beside Undo, Redo
        // and Paste. No inline predictions: grey text inside Markdown source is noise. (On iPhone,
        // correcting brings iOS's suggestion row between the formatting bar and the keys: that's
        // where a correction shows before it's made, and where it's turned down.)
        autocorrectionType = UIDevice.current.userInterfaceIdiom == .phone ? .yes : .no
        spellCheckingType = .yes
        inlinePredictionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        autocapitalizationType = .sentences
        dataDetectorTypes = []
        allowsEditingTextAttributes = false
        adjustsFontForContentSizeCategory = true
        accessibilityIdentifier = "editor.text"
        accessibilityLabel = L10n.text("Markdown")

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: MarkdownEditorView, _) in
            self.updateFont()
        }
        // The formatting bar is shorter where the height is compact (iPhone in landscape). It lives
        // in the keyboard's window, which doesn't say so: the editor's traits do.
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: MarkdownEditorView, _) in
            self.formattingBar.updateSize()
            if self.isFirstResponder { self.reloadInputViews() }
        }
        // Find and Replace (⌘F, ⌘G, ⇧⌘G, and the More menu).
        isFindInteractionEnabled = true
        updateFormattingBar()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillChangeFrame(_:)),
                                               name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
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

    /// The text column of `DocumentLayout`, as the preview's: the same margins and width.
    func updateInsets() {
        let side = DocumentLayout.sideInsets(width: bounds.width, safeLeft: safeAreaInsets.left, safeRight: safeAreaInsets.right)
        let insets = UIEdgeInsets(top: 12, left: side.left, bottom: 24, right: side.right)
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

    /// Scrolls so source line `line` (fractional: part way through it) is at the top.
    func scroll(toSourceLine line: Double) {
        let ns = textStorage.string as NSString
        let target = max(1, Int(line))
        guard target > 1 || line > 1 else { return scrollToTop() }
        var current = 1, location = ns.length
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, _, stop in
            if current == target { location = range.location; stop.pointee = true }
            current += 1
        }
        let paragraph = ns.paragraphRange(for: NSRange(location: min(location, ns.length), length: 0))
        let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let y = rect.minY + rect.height * (line - Double(target)) + textContainerInset.top - adjustedContentInset.top
        let maxY = max(-adjustedContentInset.top, contentSize.height - bounds.height + adjustedContentInset.bottom)
        setContentOffset(CGPoint(x: 0, y: min(maxY, max(-adjustedContentInset.top, y))), animated: false)
    }

    func scrollToTop() {
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: false)
    }

    var isScrolledToTop: Bool { contentOffset.y <= -adjustedContentInset.top + 1 }

    /// Whether the view is scrolled to the end of the text (the preview then shows its end too).
    var isScrolledToBottom: Bool {
        contentOffset.y + bounds.height - adjustedContentInset.bottom >= contentSize.height - 2
    }

    // MARK: Formatting

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(formatBold(_:)) || action == #selector(formatItalic(_:))
            || action == #selector(insertMarkdownLink(_:)) { return isEditable }
        // Rich-text styling: Markdown is written with the actions above instead. (Answering these
        // also made iPadOS add its own B / I / U button to the shortcuts bar, beside the bar's.)
        if action == #selector(toggleBoldface(_:)) || action == #selector(toggleItalics(_:))
            || action == #selector(toggleUnderline(_:)) { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    /// ⌘B: `**text**`.
    @objc func formatBold(_ sender: Any?) { apply(.bold) }

    /// ⌘I: `_text_` (as the Mac editor writes it).
    @objc func formatItalic(_ sender: Any?) { apply(.italic) }

    /// ⌘K: `[text](https://)`, or back to the text inside a link.
    @objc func insertMarkdownLink(_ sender: Any?) { apply(.link) }

    /// Bold, Italic and Link with their shortcuts: the menu bar's Format items on iPad
    /// (AppDelegate.buildMenu), key commands on iPhone, where there's no menu bar.
    static func formatKeyCommands() -> [UIKeyCommand] {
        [UIKeyCommand(title: L10n.text("Bold"), action: #selector(formatBold(_:)), input: "b", modifierFlags: .command),
         UIKeyCommand(title: L10n.text("Italic"), action: #selector(formatItalic(_:)), input: "i", modifierFlags: .command),
         UIKeyCommand(title: L10n.text("Link"), action: #selector(insertMarkdownLink(_:)), input: "k", modifierFlags: .command)]
    }

    override var keyCommands: [UIKeyCommand]? {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return super.keyCommands }
        return (super.keyCommands ?? []) + Self.formatKeyCommands()
    }

    /// Applies a formatting action to the selection (or at the caret), as one step to undo.
    func apply(_ action: FormattingAction) {
        guard isEditable else { return }
        let edit = action.edit(in: textStorage.string as NSString, selection: selectedRange)
        // Through UITextInput, so the change is undoable like typing, and the delegate hears it.
        guard let start = position(from: beginningOfDocument, offset: edit.range.location),
              let end = position(from: start, offset: edit.range.length),
              let range = textRange(from: start, to: end) else { return }
        replace(range, withText: edit.replacement)
        undoManager?.setActionName(action.title)
        selectedRange = edit.selection
        scrollRangeToVisible(edit.selection)
    }

    // MARK: Formatting bar

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        formattingBar.updateSize() // the height class may have changed while the keyboard was down
        return super.becomeFirstResponder()
    }

    private lazy var formattingBar = FormattingBar(editor: self)
    /// The iPad shortcuts bar's own groups (undo, redo, paste), kept ahead of the formatting.
    private lazy var systemLeadingGroups = inputAssistantItem.leadingBarButtonGroups
    private lazy var systemTrailingGroups = inputAssistantItem.trailingBarButtonGroups

    /// Whether the on-screen keyboard is showing (as of the keyboard's last frame change). Starts
    /// out true, so the bar is ready for the keys; it's the last state seen, for every editor.
    private(set) static var softwareKeyboardShown = true

    /// The formatting buttons go with the on-screen keyboard: on iPhone a row above it, on iPad in
    /// its shortcuts bar. With a hardware keyboard there are no keys on screen to go with (iPadOS
    /// shows its own small shortcuts bar, an iPhone nothing): then there are none (⌘B, ⌘I, ⌘K…
    /// instead). The launch hook shows them anyway, for the UI tests.
    func updateFormattingBar() {
        let show = Self.softwareKeyboardShown || TestHooks.showsFormattingBar
        let shown: Bool
        if UIDevice.current.userInterfaceIdiom == .pad {
            shown = inputAssistantItem.trailingBarButtonGroups.count > systemTrailingGroups.count
            guard show != shown else { return }
            inputAssistantItem.leadingBarButtonGroups = systemLeadingGroups + (show ? formattingBar.inlineGroups : [])
            inputAssistantItem.trailingBarButtonGroups = systemTrailingGroups + (show ? formattingBar.blockGroups : [])
        } else {
            shown = inputAccessoryView != nil
            guard show != shown else { return }
            inputAccessoryView = show ? formattingBar : nil
        }
        if isFirstResponder { reloadInputViews() }
    }

    /// The keyboard came up, went, or changed (keys shown or hidden, a hardware keyboard attached
    /// or detached). The bar's own height (44) or iPadOS's small shortcuts bar (about 70) alone
    /// don't count as keys, so taking the bar away when there are none doesn't bring it back.
    @objc private func keyboardWillChangeFrame(_ notification: Notification) {
        guard isFirstResponder, let screen = window?.screen.bounds,
              let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        Self.softwareKeyboardShown = SoftwareKeyboard.isShown(keyboardFrame: frame, screen: screen)
        updateFormattingBar()
    }
}
