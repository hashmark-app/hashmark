import AppKit
import WebKit

/// Holds the preview's web view and, when Find is used in the preview, the standard find bar
/// above it (Edit ▸ Find in preview-only mode, or with the preview focused in split view).
///
/// The find bar is AppKit's own `NSTextFinder` UI. WKWebView implements the text finder's
/// client methods (asynchronous match finding, scrolling to and selecting a match, the
/// match highlights), and WebKit searches the page in its own process, so finding in a
/// 10 MB document doesn't block the app.
final class PreviewFindHost: NSView, NSTextFinderBarContainer {
    /// The web view, laid out below the find bar.
    var content: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let content { content.translatesAutoresizingMaskIntoConstraints = true; addSubview(content) }
            needsLayout = true
        }
    }

    var findBarView: NSView? {
        didSet {
            if oldValue !== findBarView { oldValue?.removeFromSuperview() }
            needsLayout = true
        }
    }

    var isFindBarVisible = false {
        didSet {
            if isFindBarVisible, let bar = findBarView, bar.superview !== self { addSubview(bar) }
            if !isFindBarVisible {
                let focusWasInBar = window?.focusIsIn(findBarView) ?? false
                findBarView?.removeFromSuperview()
                if focusWasInBar, let content { window?.returnFocus(to: content) }
            }
            needsLayout = true
        }
    }

    func contentView() -> NSView? { content }
    func findBarViewDidChangeHeight() { needsLayout = true }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        var top: CGFloat = 0
        if isFindBarVisible, let bar = findBarView {
            // The window's content runs under the toolbar (the web view insets its page by the
            // safe area); the bar goes below the toolbar, as the editor's does.
            let toolbar = safeAreaInsets.top
            let height = bar.frame.height
            bar.frame = NSRect(x: 0, y: toolbar, width: bounds.width, height: height)
            top = toolbar + height
        }
        content?.frame = NSRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }
}

/// The editor's scroll view. When its find bar closes (Esc or Done) while the bar has keyboard
/// focus, focus goes back to the text view, as in TextEdit (otherwise it's left nowhere: typing
/// goes nowhere and Find Next is disabled).
final class FindBarScrollView: NSScrollView {
    override var isFindBarVisible: Bool {
        get { super.isFindBarVisible }
        set {
            let closing = super.isFindBarVisible && !newValue
            let focusWasInBar = closing && (window?.focusIsIn(findBarView) ?? false)
            super.isFindBarVisible = newValue
            if focusWasInBar, let documentView { window?.returnFocus(to: documentView) }
        }
    }
}

extension NSWindow {
    /// Whether keyboard focus is in `view` (a text field being edited counts through its field
    /// editor), or nowhere (the window itself).
    func focusIsIn(_ view: NSView?) -> Bool {
        guard let responder = firstResponder else { return true }
        if responder === self { return true }
        var candidate = responder as? NSView
        if let editor = responder as? NSTextView, editor.isFieldEditor { candidate = editor.delegate as? NSView ?? editor }
        guard let view else { return false }
        while let current = candidate {
            if current === view { return true }
            candidate = current.superview
        }
        return false
    }

    /// Makes `view` first responder once AppKit has finished closing the bar.
    func returnFocus(to view: NSView) {
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, view.window === self, self.focusIsLost else { return }
            self.makeFirstResponder(view)
        }
    }

    /// No view in this window has keyboard focus (the window itself has it, or a field editor
    /// left over from a field that's gone).
    var focusIsLost: Bool {
        guard let responder = firstResponder, responder !== self else { return true }
        if let editor = responder as? NSTextView, editor.isFieldEditor { return (editor.delegate as? NSView)?.window !== self }
        if let view = responder as? NSView { return view.window !== self }
        return false
    }
}
