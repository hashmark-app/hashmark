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
            if !isFindBarVisible { findBarView?.removeFromSuperview() }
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
