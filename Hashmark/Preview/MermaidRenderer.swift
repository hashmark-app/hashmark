#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import HashmarkCore
import WebKit

extension Notification.Name {
    /// Posted on the main thread when new diagrams were added to `DiagramCache`.
    static let diagramsRendered = Notification.Name("MDRDiagramsRendered")
}

/// Renders Mermaid diagrams to SVG in a hidden, isolated web view.
///
/// Mermaid needs a real DOM to measure text, so it can't run in JavaScriptCore
/// alone. The renderer page is locked down like the preview: page JavaScript is
/// disabled (Mermaid runs in a private content world), its CSP allows no network
/// access, the data store is non-persistent and it can never navigate. Mermaid
/// runs with `securityLevel: "strict"`.
///
/// The SVG it produces is shown in the preview only as `<img src="data:…">`, where
/// SVG is inert (no script, no external loads, no effect on the page).
final class MermaidRenderer: NSObject, WKNavigationDelegate {
    static let shared = MermaidRenderer()

    static let timeout: TimeInterval = 20

    private var webView: WKWebView?
    /// Whether the hidden web view that draws diagrams exists (it's made for the first diagram).
    var hasWebView: Bool { webView != nil }
    #if canImport(AppKit)
    private var hostWindow: NSWindow?
    #endif
    private var isReady = false
    private var queue: [String] = []
    private var inFlight: String?
    private var waiters: [() -> Void] = []
    private var timeoutItem: DispatchWorkItem?
    private let world = WKContentWorld.world(name: "HashmarkMermaid")

    private static let pageHTML = """
    <!doctype html><html><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'">
    </head><body style="width:1600px"><div id="mdr-stage"></div></body></html>
    """

    private static let renderScript = """
    const out = {};
    for (const theme of ["default", "dark"]) {
      mermaid.initialize({
        startOnLoad: false, securityLevel: "strict", theme: theme,
        htmlLabels: false, flowchart: { htmlLabels: false }, maxTextSize: 50000, maxEdges: 2000,
        fontFamily: "-apple-system, BlinkMacSystemFont, 'Helvetica Neue', sans-serif"
      });
      const id = "mdr" + Math.random().toString(36).slice(2);
      let svg;
      try {
        svg = (await mermaid.render(id, source, document.getElementById("mdr-stage"))).svg;
      } catch (e) {
        for (const el of document.querySelectorAll("#d" + id + ", #" + id)) el.remove();
        return { error: String((e && (e.message || e.str)) || e).slice(0, 500) };
      }
      const doc = new DOMParser().parseFromString(svg, "image/svg+xml");
      const root = doc.documentElement;
      if (!root || root.nodeName.toLowerCase() !== "svg") return { error: "Mermaid produced no SVG" };
      const box = (root.getAttribute("viewBox") || "").split(/[\\s,]+/).map(Number);
      if (box.length === 4 && box[2] > 0 && box[3] > 0) {
        root.setAttribute("width", String(Math.ceil(box[2])));
        root.setAttribute("height", String(Math.ceil(box[3])));
      }
      root.style.removeProperty("max-width");
      for (const s of root.querySelectorAll("script")) s.remove();
      out[theme] = new XMLSerializer().serializeToString(root);
    }
    return { light: out["default"], dark: out["dark"] };
    """

    /// Renders every source that isn't cached yet; `completion` runs (on the main
    /// thread) once they are all done or failed.
    func render(_ sources: [String], completion: (() -> Void)? = nil) {
        dispatchPrecondition(condition: .onQueue(.main))
        let missing = sources.filter { DiagramCache.shared.entry(for: $0) == nil && !queue.contains($0) && inFlight != $0 }
        queue.append(contentsOf: missing)
        if let completion {
            if queue.isEmpty && inFlight == nil { completion() } else { waiters.append(completion) }
        }
        ensureWebView()
        pump()
    }

    var isIdle: Bool { queue.isEmpty && inFlight == nil }

    /// The decompressed script, prepared in the background as a document with diagrams opens.
    private static let preparedLock = NSLock()
    private static var prepared: String?
    private static var preparing = false

    /// Decompresses mermaid.min.js in the background if `text` has a Mermaid block, so the first
    /// diagram doesn't wait for it (called as a document is read).
    static func prepareScript(ifNeededFor text: String) {
        guard text.contains("```mermaid") || text.contains("~~~mermaid") else { return }
        let start = preparedLock.withLock { () -> Bool in
            guard prepared == nil, !preparing else { return false }
            preparing = true
            return true
        }
        guard start else { return }
        DispatchQueue.global(qos: .utility).async {
            let script = mermaidScript(in: scriptBundle)
            preparedLock.withLock { prepared = script; preparing = false }
        }
    }

    /// The bundle mermaid.min.js.lzfse is in: the app's (the `hashmark` tool, which lives inside
    /// the app, points this at it).
    static var scriptBundle: Bundle = .main

    /// The script: prepared already, or decompressed now.
    private static func loadScript() -> String? {
        if let script = preparedLock.withLock({ prepared }) { return script }
        return mermaidScript(in: scriptBundle)
    }

    /// mermaid.min.js, shipped LZFSE-compressed (1.7 MB instead of 5.8 MB; decompressing takes ~7 ms).
    static func mermaidScript(in bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "mermaid.min.js", withExtension: "lzfse"),
              let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func ensureWebView() {
        guard webView == nil, !queue.isEmpty else { return }
        guard let script = Self.loadScript() else {
            failAll("Mermaid is not available")
            return
        }
        let configuration = WKWebViewConfiguration()
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = preferences
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true, in: world))
        controller.addUserScript(WKUserScript(source: "window.webkit.messageHandlers.mdrMermaid.postMessage(typeof mermaid);",
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        controller.add(ReadyHandler(self), contentWorld: world, name: "mdrMermaid")
        configuration.userContentController = controller

        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1600, height: 1200), configuration: configuration)
        webView.navigationDelegate = self
        #if canImport(AppKit)
        // Offscreen window: keeps layout (text measurement) running at full speed.
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1600, height: 1200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderOut(nil)
        hostWindow = window
        #else
        // In the app's window, far off screen: a web view outside any window may be suspended.
        webView.frame.origin = CGPoint(x: -20_000, y: -20_000)
        webView.isAccessibilityElement = false
        webView.accessibilityElementsHidden = true
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.addSubview(webView)
        #endif
        self.webView = webView
        OpenTrace.mark("mermaid web view created")
        isReady = false
        webView.loadHTMLString(Self.pageHTML, baseURL: nil)
    }

    fileprivate func pageReported(_ value: Any) {
        guard (value as? String) == "object" else {
            failAll("Mermaid failed to load")
            return
        }
        isReady = true
        pump()
    }

    private func pump() {
        guard isReady, inFlight == nil, let webView, !queue.isEmpty else {
            if isIdle { finishWaiters() }
            return
        }
        let source = queue.removeFirst()
        inFlight = source
        let timeout = DispatchWorkItem { [weak self] in self?.timedOut(source) }
        timeoutItem = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout, execute: timeout)
        webView.callAsyncJavaScript(Self.renderScript, arguments: ["source": source], in: nil, in: world) { [weak self] result in
            guard let self, self.inFlight == source else { return }
            self.timeoutItem?.cancel()
            let entry: DiagramCache.Entry
            switch result {
            case .success(let value):
                let dict = value as? [String: Any]
                if let light = dict?["light"] as? String, let dark = dict?["dark"] as? String {
                    entry = .rendered(light: Self.dataURL(light), dark: Self.dataURL(dark))
                } else {
                    entry = .failed((dict?["error"] as? String) ?? "Invalid diagram")
                }
            case .failure(let error):
                entry = .failed(error.localizedDescription)
            }
            self.complete(source, with: entry)
        }
    }

    static func dataURL(_ svg: String) -> String {
        "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString()
    }

    private var hasDrawnOne = false

    private func complete(_ source: String, with entry: DiagramCache.Entry) {
        if !hasDrawnOne {
            hasDrawnOne = true
            OpenTrace.mark("first diagram drawn")
        }
        DiagramCache.shared.store(entry, for: source)
        inFlight = nil
        NotificationCenter.default.post(name: .diagramsRendered, object: self)
        pump()
    }

    private func timedOut(_ source: String) {
        guard inFlight == source else { return }
        // A diagram that hangs Mermaid: give up on it and start a fresh web view.
        tearDown()
        complete(source, with: .failed("Rendering timed out"))
        ensureWebView()
    }

    private func failAll(_ message: String) {
        let sources = queue + (inFlight.map { [$0] } ?? [])
        queue = []
        inFlight = nil
        for source in sources { DiagramCache.shared.store(.failed(message), for: source) }
        tearDown()
        if !sources.isEmpty { NotificationCenter.default.post(name: .diagramsRendered, object: self) }
        finishWaiters()
    }

    private func finishWaiters() {
        guard isIdle else { return }
        let callbacks = waiters
        waiters = []
        callbacks.forEach { $0() }
    }

    private func tearDown() {
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        #if canImport(AppKit)
        hostWindow?.contentView = nil
        hostWindow?.close()
        hostWindow = nil
        #else
        webView?.removeFromSuperview()
        #endif
        webView = nil
        isReady = false
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // Only the initial about:blank load; never any navigation.
        let isInitial = navigationAction.request.url?.absoluteString == "about:blank" && navigationAction.navigationType == .other
        decisionHandler(isInitial ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let inFlight {
            let source = inFlight
            tearDown()
            complete(source, with: .failed("Rendering failed"))
            ensureWebView()
        } else {
            tearDown()
        }
    }
}

private final class ReadyHandler: NSObject, WKScriptMessageHandler {
    weak var target: MermaidRenderer?
    init(_ target: MermaidRenderer) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.pageReported(message.body)
    }
}
