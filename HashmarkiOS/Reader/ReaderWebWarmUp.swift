import UIKit
import WebKit

/// Starts a WebContent process before the first document opens, so the first reader page does not
/// wait for a cold launch (4 to 40 s on a loaded machine). It loads a blank page in an off-screen
/// web view with the reader's configuration, after the first frame so startup isn't delayed, and is
/// released once the first real reader page has loaded (that page's own process stays up).
/// Aimed at the first-load miss family of issue #6.
@MainActor
enum ReaderWebWarmUp {
    private static var webView: WKWebView?
    private static var scheduled = false
    private static var finished = false

    /// Call once the window is on screen: starts after the first frame.
    static func startAfterFirstFrame() {
        guard !scheduled, !finished else { return }
        scheduled = true
        DispatchQueue.main.async {
            DispatchQueue.main.async { start() }
        }
    }

    private static func start() {
        guard webView == nil, !finished else { return }
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: configuration)
        view.isHidden = true
        webView = view
        view.loadHTMLString("<html><body></body></html>", baseURL: nil)
    }

    /// The first real reader page has loaded: the warm-up view is no longer needed.
    static func readerPageLoaded() {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView = nil
    }
}
