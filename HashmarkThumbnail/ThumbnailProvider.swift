import AppKit
import HashmarkCore
import OSLog
import QuickLookThumbnailing
import WebKit

/// `log stream --predicate 'subsystem == "com.toddw.Hashmark.Thumbnail"'` shows each request.
let thumbnailLog = Logger(subsystem: "com.toddw.Hashmark.Thumbnail", category: "thumbnail")

/// Finder icons for markdown files: the top of the rendered page, drawn by the same
/// renderer, sanitizer and stylesheet as the app (and the Space-bar preview).
///
/// The page is inert: JavaScript is disabled, the CSP allows no network access
/// (local images are inlined as data: URLs), and the web view never navigates.
final class ThumbnailProvider: QLThumbnailProvider {
    override init() {
        super.init()
        thumbnailLog.notice("provider started")
    }

    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        thumbnailLog.notice("thumbnail requested, \(Int(request.maximumSize.width))x\(Int(request.maximumSize.height)) pt")
        let markdown: String
        do {
            let data = try Data(contentsOf: request.fileURL, options: .mappedIfSafe)
            let text = data.count <= 4 * 1024 * 1024 ? try TextDecoding.decode(data) : String(decoding: data.prefix(65_536), as: UTF8.self)
            markdown = String(text.prefix(12_000)) // the thumbnail only shows the first screenful
        } catch {
            return handler(nil, error)
        }
        let (html, _) = QuickLookHTML.build(markdown: markdown, title: request.fileURL.lastPathComponent,
                                            directory: request.fileURL.deletingLastPathComponent(), inlineImages: true)
        let height = request.maximumSize.height
        let size = CGSize(width: (height * 0.773).rounded(), height: height)
        DispatchQueue.main.async {
            PageSnapshotter.snapshot(html: html, aspect: size.width / size.height) { image in
                thumbnailLog.notice("page drawn: \(image == nil ? "no (plain fallback)" : "yes", privacy: .public)")
                handler(QLThumbnailReply(contextSize: size, currentContextDrawing: { () -> Bool in
                    let rect = NSRect(origin: .zero, size: size)
                    if let image {
                        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
                    } else {
                        MarkdownThumbnail.draw(markdown, in: rect) // WebKit unavailable: plain fallback
                    }
                    NSColor(white: 0.8, alpha: 1).setStroke()
                    NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
                    return true
                }), nil)
            }
        }
    }
}

/// Renders HTML offscreen (light appearance, no script, no network) and snapshots the top of the page.
final class PageSnapshotter: NSObject, WKNavigationDelegate {
    private static var active = Set<PageSnapshotter>()
    private let webView: WKWebView
    private let window: NSWindow
    private var completion: ((NSImage?) -> Void)?

    static let pageWidth: CGFloat = 720

    static func snapshot(html: String, aspect: CGFloat, completion: @escaping (NSImage?) -> Void) {
        let snapshotter = PageSnapshotter(height: (pageWidth / max(aspect, 0.2)).rounded(), completion: completion)
        active.insert(snapshotter)
        snapshotter.webView.loadHTMLString(html, baseURL: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { snapshotter.finish(nil) }
    }

    private init(height: CGFloat, completion: @escaping (NSImage?) -> Void) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let frame = NSRect(x: 0, y: 0, width: Self.pageWidth, height: height)
        webView = WKWebView(frame: frame, configuration: configuration)
        webView.appearance = NSAppearance(named: .aqua)
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        self.completion = completion
        super.init()
        webView.navigationDelegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only the initial load of our own HTML; links never navigate.
        decisionHandler(navigationAction.navigationType == .other && navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(nil) }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Give images and MathML a moment to lay out, then capture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [self] in
            webView.takeSnapshot(with: nil) { image, _ in self.finish(image) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(nil) }

    private func finish(_ image: NSImage?) {
        guard let completion else { return }
        self.completion = nil
        completion(image)
        webView.navigationDelegate = nil
        window.contentView = nil
        Self.active.remove(self)
    }
}
