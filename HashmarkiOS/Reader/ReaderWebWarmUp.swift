import UIKit
import WebKit

/// Starts a WebContent process before the first document opens, so the first reader page does not
/// wait for a cold launch (4 to 40 s on a loaded machine). It loads a blank page in an off-screen
/// web view with the reader's configuration, after the first frame so startup isn't delayed, and is
/// released once the first real reader page has loaded (that page's own process stays up).
/// Aimed at the first-load miss family of issue #6.
/// (Main thread only: it is called from the scene, a web view's delegate and the tests.)
enum ReaderWebWarmUp {
    private static var webView: WKWebView?
    private static var observerKeptAlive: LoadObserver?
    private static var scheduled = false
    private static var finished = false
    private static var startedAt: TimeInterval?
    private static var loadedAfter: TimeInterval?
    /// Tests: the warm-up page has finished loading.
    static var hasLoaded: Bool { loadedAfter != nil }
    /// Tests: where the warm-up stands, for the first-load timings they log.
    static var status: String {
        if let loadedAfter { return String(format: "warm-up page loaded in %.2f s%@", loadedAfter, finished ? ", released" : "") }
        if startedAt != nil { return "warm-up page still loading" }
        return "warm-up not started"
    }

    /// Call once the window is on screen: starts after the first frame.
    static func startAfterFirstFrame() {
        // HASHMARK_NO_WEB_WARMUP turns it off, to measure what it gives (see the first-load comparison in CI).
        guard ProcessInfo.processInfo.environment["HASHMARK_NO_WEB_WARMUP"] == nil else { return }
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
        let started = ProcessInfo.processInfo.systemUptime
        startedAt = started
        let observer = LoadObserver { loadedAfter = ProcessInfo.processInfo.systemUptime - started }
        view.navigationDelegate = observer
        observerKeptAlive = observer
        view.loadHTMLString("<html><body></body></html>", baseURL: nil)
    }

    /// The first real reader page has loaded: the warm-up view is no longer needed.
    static func readerPageLoaded() {
        guard !finished else { return }
        finished = true
        webView?.stopLoading()
        webView = nil
        observerKeptAlive = nil
    }
}

private final class LoadObserver: NSObject, WKNavigationDelegate {
    private let onFinish: () -> Void
    init(_ onFinish: @escaping () -> Void) { self.onFinish = onFinish }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish() }
}
