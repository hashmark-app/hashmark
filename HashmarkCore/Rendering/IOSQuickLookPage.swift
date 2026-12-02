import Foundation
#if canImport(UIKit)
import UIKit
import WebKit
#endif

/// The page Files shows for a Markdown preview or thumbnail. Same renderer and stylesheet
/// as the iOS reader, including light and dark (`color-scheme`).
public enum IOSQuickLookPage {
    /// The reader's extra CSS, copied so the extension does not link the app target.
    public static let readerCSS = """
    body { font: -apple-system-body; line-height: 1.6; -webkit-text-size-adjust: 100%; }
    #mdr-content { padding-left: 16px; padding-right: 16px; }
    """

    /// The reader's page. A thumbnail passes `eagerMathLimit` so a long file does not
    /// typeset every equation into the icon. With no equations in what is drawn, the
    /// page omits KaTeX's stylesheet (it is hundreds of kilobytes, and an icon never shows it).
    public static func html(markdown: String, title: String, eagerMathLimit: Int? = nil) -> String {
        let options = RenderOptions(eagerMathLimit: eagerMathLimit)
        var body = MarkdownRenderer.render(markdown, options: options).html
        if eagerMathLimit != nil {
            body = body.replacingOccurrences(of: HTMLSanitizer.mathPlaceholderPrefix, with: "<span class=\"mdr-math\"")
        }
        return PreviewTemplate.html(allowRemoteImages: false, body: body, title: title, quickLook: true, themeCSS: readerCSS)
    }

    #if canImport(UIKit)
    /// The image Files shows: the top of the page, drawn with script and storage off.
    /// The thumbnail extension and the reader tests share this so a capture is the same drawing.
    public static func snapshot(html: String, size: CGSize, scale: CGFloat, completion: @escaping (UIImage?) -> Void) {
        IOSPageSnapshotter.snapshot(html: html, size: size, scale: scale, completion: completion)
    }

    /// A plain drawing when WebKit cannot snapshot. Used only as a fallback.
    public static func drawPlain(_ markdown: String, in rect: CGRect) {
        UIColor.systemBackground.setFill()
        UIBezierPath(rect: rect).fill()
        let text = String(markdown.prefix(400)) as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.preferredFont(forTextStyle: .caption2),
            .foregroundColor: UIColor.label,
        ]
        text.draw(in: rect.insetBy(dx: 8, dy: 8), withAttributes: attributes)
    }
    #endif
}

#if canImport(UIKit)
/// Draws the page offscreen and returns an image of the top. One web view, released after the shot.
final class IOSPageSnapshotter: NSObject, WKNavigationDelegate {
    private static var active = Set<IOSPageSnapshotter>()
    private let webView: WKWebView
    private var completion: ((UIImage?) -> Void)?

    static func snapshot(html: String, size: CGSize, scale: CGFloat, completion: @escaping (UIImage?) -> Void) {
        let snapshotter = IOSPageSnapshotter(completion: completion)
        active.insert(snapshotter)
        snapshotter.webView.loadHTMLString(html, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { snapshotter.finish(nil) }
        _ = size
        _ = scale
    }

    private init(completion: @escaping (UIImage?) -> Void) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: CGRect(origin: .zero, size: CGSize(width: 390, height: 520)), configuration: configuration)
        self.completion = completion
        super.init()
        webView.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: 0, width: webView.bounds.width, height: min(webView.bounds.height, 520))
        webView.takeSnapshot(with: config) { [weak self] image, _ in
            self?.finish(image)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(nil) }

    private func finish(_ image: UIImage?) {
        guard let completion else { return }
        self.completion = nil
        completion(image)
        webView.navigationDelegate = nil
        Self.active.remove(self)
    }
}
#endif
