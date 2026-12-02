import AppKit
import HashmarkCore
import WebKit

/// Owns the locked-down WKWebView that displays rendered markdown.
///
/// Security layers (each sufficient on its own to stop script execution):
///  1. All HTML is rebuilt by `HTMLSanitizer` from an allowlist.
///  2. Page JavaScript is disabled (`allowsContentJavaScript = false`); only the
///     app's own bridge script runs, in an isolated content world.
///  3. A strict Content-Security-Policy (header + meta) forbids scripts, frames,
///     plugins, forms and all network access except images (remote images only
///     if the user opts in).
///  4. The page can never navigate: link clicks are intercepted and only
///     http/https/mailto are handed to the system; non-persistent data store;
///     no referrer; DNS prefetch off.
final class PreviewController: NSObject {
    static let messageName = "mdr"
    let webView: WKWebView
    private let schemeHandler = PreviewSchemeHandler()
    private let world = WKContentWorld.world(name: "HashmarkBridge")

    private var isReady = false
    private var pendingHTML: String?
    private var currentHTML = ""
    private var pendingScrollLine: Double?
    private var readyCallbacks: [() -> Void] = []
    /// True once rendered content has been inserted into the page (for open-time measurement).
    private(set) var hasShownContent = false
    /// When the first rendered content appeared.
    var onFirstContent: (() -> Void)?

    var onToggleTask: ((_ line: Int, _ checked: Bool) -> Void)?
    /// Table cell editing: returns the reply for the bridge (cell source, or success).
    var onTableMessage: ((TableMessage) -> Any?)?

    enum TableMessage {
        case cellSource(line: Int, row: Int, column: Int)
        case setCell(line: Int, row: Int, column: Int, text: String)
        case addRow(line: Int)
    }
    var onOpenDocument: ((URL) -> Void)?
    /// Overrides how activated links are handled (tests use this to avoid opening a browser).
    var linkActionHandler: ((LinkAction) -> Void)?

    var allowRemoteImages: Bool {
        didSet {
            guard allowRemoteImages != oldValue else { return }
            schemeHandler.allowRemoteImages = allowRemoteImages
            reloadTemplate()
        }
    }

    /// Theme stylesheet layered over the base preview CSS.
    var themeCSS: String = "" {
        didSet {
            guard themeCSS != oldValue else { return }
            schemeHandler.themeCSS = themeCSS
            reloadTemplate()
        }
    }

    init(allowRemoteImages: Bool, themeCSS: String = "") {
        self.allowRemoteImages = allowRemoteImages
        self.themeCSS = themeCSS
        schemeHandler.allowRemoteImages = allowRemoteImages
        schemeHandler.themeCSS = themeCSS

        let configuration = WKWebViewConfiguration()
        // The preview isn't a text editor (only table cells are edited, as plain text):
        // inline predictions add nothing, and with a selection in the page (e.g. after Find)
        // WebKit re-checked them across the whole render tree on every update, which took
        // 15 minutes for a 10 MB document (docs/perf-audit.md).
        configuration.allowsInlinePredictions = false
        let pagePreferences = WKWebpagePreferences()
        pagePreferences.allowsContentJavaScript = false
        configuration.defaultWebpagePreferences = pagePreferences
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = true
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.suppressesIncrementalRendering = false
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: PreviewTemplate.scheme)

        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: PreviewTemplate.bridgeScript,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: true,
                                              in: world))
        configuration.userContentController = controller

        webView = PreviewWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 800), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.allowsMagnification = true
        webView.isInspectable = false
        webView.setAccessibilityIdentifier("preview")
        // Hidden (showing the window background) until the first rendered content is in,
        // so opening a document never flashes an empty white page.
        webView.isHidden = true
        super.init()

        controller.add(WeakMessageHandler(self), contentWorld: world, name: Self.messageName)
        controller.addScriptMessageHandler(WeakReplyHandler(self), contentWorld: world, name: "mdrTable")
        controller.addScriptMessageHandler(WeakMathHandler(self), contentWorld: world, name: "mdrMath")
        webView.navigationDelegate = self
        webView.uiDelegate = self
        reloadTemplate()
    }

    deinit {
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    var documentDirectory: URL? {
        didSet {
            guard documentDirectory?.standardizedFileURL != oldValue?.standardizedFileURL else { return }
            reloadTemplate()
        }
    }

    /// Loads the page again so local images resolve, after access to the folder was granted.
    func reloadLocalFiles() {
        reloadTemplate()
    }

    private func reloadTemplate() {
        isReady = false
        schemeHandler.setDocumentDirectory(documentDirectory)
        pendingHTML = currentHTML
        webView.load(URLRequest(url: schemeHandler.templateURL))
    }

    // MARK: Content

    /// Called after changed lines were highlighted (live reload); used to measure latency.
    var onFlash: ((_ lines: ClosedRange<Int>) -> Void)?

    /// - Parameter flash: source lines to highlight briefly (the parts another app just changed).
    /// - Parameter lineShift: for reloads, source lines after `after` moved by `delta` (keeps the view's top block in place).
    func setHTML(_ html: String, flash: ClosedRange<Int>? = nil, lineShift: (after: Int, delta: Int)? = nil,
                 shown: (() -> Void)? = nil) {
        currentHTML = html
        diagramPatches = []
        guard isReady else {
            // `shown` waits until the page has loaded and holds this HTML.
            pendingHTML = html
            if let shown { readyCallbacks.append(shown) }
            return
        }
        push(html, shift: lineShift) { [weak self] in
            shown?()
            guard let self, let flash else { return }
            self.webView.callAsyncJavaScript("return window.__mdr.flash(first, last);",
                                             arguments: ["first": flash.lowerBound, "last": flash.upperBound],
                                             in: nil, in: self.world) { [weak self] _ in
                OpenTrace.log(String(format: "LIVE-RELOAD-PREVIEW shown=%.6f lines=%d-%d", Date().timeIntervalSince1970,
                                     flash.lowerBound, flash.upperBound))
                self?.onFlash?(flash)
            }
        }
    }

    /// Pages larger than this are handed to WebKit in pieces of about `pieceBytes`: converting
    /// a 29 MB page for one call held up the main thread for ~140 ms.
    static let piecewiseThreshold = 4_000_000
    static let pieceBytes = 1_000_000
    private var pushID = 0

    private func push(_ html: String, shift: (after: Int, delta: Int)? = nil, completion: (() -> Void)? = nil) {
        let shiftArgument: Any = shift.map { ["after": $0.after, "delta": $0.delta] } ?? NSNull()
        pushID += 1
        guard html.utf8.count > Self.piecewiseThreshold else {
            webView.callAsyncJavaScript("return window.__mdr.update(html, shift);", arguments: ["html": html, "shift": shiftArgument],
                                        in: nil, in: world) { [weak self] _ in self?.pushed(html, completion: completion) }
            return
        }
        // One piece per call, each sent when the last has arrived, so other work runs in between.
        let id = pushID
        let pieces = Self.pieces(of: html, size: Self.pieceBytes)
        func send(_ index: Int) {
            guard id == pushID else { completion?(); return } // superseded by a newer page, which shows instead
            guard index < pieces.count else {
                webView.callAsyncJavaScript("return window.__mdr.updateFromParts(id, count, shift);",
                                            arguments: ["id": id, "count": pieces.count, "shift": shiftArgument],
                                            in: nil, in: world) { [weak self] _ in self?.pushed(html, completion: completion) }
                return
            }
            webView.callAsyncJavaScript("return window.__mdr.receivePart(id, index, part);",
                                        arguments: ["id": id, "index": index, "part": String(pieces[index])],
                                        in: nil, in: world) { _ in send(index + 1) }
        }
        send(0)
    }

    /// Splits text into pieces of about `size` UTF-8 bytes, each ending at a line break (so no
    /// character is split).
    static func pieces(of text: String, size: Int) -> [Substring] {
        var pieces: [Substring] = []
        let utf8 = text.utf8
        var start = utf8.startIndex
        while start < utf8.endIndex {
            var end = utf8.index(start, offsetBy: size, limitedBy: utf8.endIndex) ?? utf8.endIndex
            while end < utf8.endIndex, utf8[end] != 0x0A { end = utf8.index(after: end) }
            if end < utf8.endIndex { end = utf8.index(after: end) }
            pieces.append(text[start..<end])
            start = end
        }
        return pieces
    }

    private func pushed(_ html: String, completion: (() -> Void)?) {
        if webView.isHidden { webView.isHidden = false }
        if !hasShownContent, !html.isEmpty {
            OpenTrace.mark("preview content inserted")
            hasShownContent = true
            onFirstContent?()
        }
        if let line = pendingScrollLine {
            pendingScrollLine = nil
            scrollToSourceLine(line)
        }
        completion?()
    }

    /// Finished diagrams put in place since the HTML was last set; reapplied if the page is
    /// reloaded from `currentHTML` (keeping this list is cheaper than rewriting a 29 MB string).
    private var diagramPatches: [(key: String, html: String)] = []

    /// Puts finished diagrams in place of their placeholders (items: placeholder key and markup).
    func replaceDiagrams(_ items: [(key: String, html: String)]) {
        guard !items.isEmpty else { return }
        diagramPatches += items
        guard isReady else { return }
        sendDiagramPatches(items)
    }

    private func sendDiagramPatches(_ items: [(key: String, html: String)]) {
        let payload = items.map { ["key": $0.key, "html": $0.html] }
        webView.callAsyncJavaScript("return window.__mdr.replaceDiagrams(items);", arguments: ["items": payload],
                                    in: nil, in: world, completionHandler: nil)
    }

    /// Runs `completion` once the latest HTML has been inserted into the page.
    func whenContentIsCurrent(_ completion: @escaping () -> Void) {
        guard isReady else {
            readyCallbacks.append(completion)
            return
        }
        push(currentHTML, completion: completion)
    }

    func scrollToSourceLine(_ line: Double) {
        guard isReady else {
            pendingScrollLine = line
            return
        }
        webView.callAsyncJavaScript("window.__mdr.scrollToLine(line);", arguments: ["line": line],
                                    in: nil, in: world, completionHandler: nil)
    }

    /// Diagnostic/test helper: what the page currently shows.
    func snapshot(_ completion: @escaping ([String: Any]?) -> Void) {
        webView.callAsyncJavaScript("return window.__mdr.snapshot();", arguments: [:], in: nil, in: world) { result in
            completion((try? result.get()) as? [String: Any])
        }
    }

    /// Evaluates arbitrary script in the bridge world (tests only).
    func evaluateInBridgeWorld(_ script: String, completion: @escaping (Result<Any, Error>) -> Void) {
        webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: world, completionHandler: completion)
    }

    /// Calls `completion` once this web view's page has loaded. The next print web view waits
    /// for this, so several do not start on one turn of the run loop.
    func whenPageReady(_ completion: @escaping () -> Void) {
        if isReady { completion() } else { readyCallbacks.append(completion) }
    }

    /// Calls `completion` once the page's math fonts are loaded (all of KaTeX's faces, when the
    /// page has math), so printing never catches a fallback font.
    func whenMathFontsLoaded(_ completion: @escaping () -> Void) {
        evaluateInBridgeWorld("""
            if (document.querySelector('.katex')) {
              await Promise.all([...document.fonts].filter(f => f.family.replace(/["']/g, '').startsWith('KaTeX')).map(f => f.load().catch(() => null)));
            }
            await document.fonts.ready;
            return 1;
            """) { _ in completion() }
    }

    /// Runs `script` in the app's own script world with `arguments` as its variables.
    func evaluateInBridgeWorld(arguments: [String: Any], _ script: String) {
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: world, completionHandler: nil)
    }

    /// Inserts HTML bypassing the sanitizer. Used only by tests to verify the
    /// other security layers independently.
    func _unsafeSetRawHTMLForTesting(_ html: String, completion: @escaping () -> Void) {
        currentHTML = html
        if isReady { push(html, completion: completion) } else { pendingHTML = html; readyCallbacks.append(completion) }
    }

    private func becameReady() {
        OpenTrace.mark("preview page ready")
        isReady = true
        let html = pendingHTML ?? currentHTML
        pendingHTML = nil
        let callbacks = readyCallbacks
        readyCallbacks = []
        push(html) { [weak self] in
            if let self, !self.diagramPatches.isEmpty { self.sendDiagramPatches(self.diagramPatches) }
            callbacks.forEach { $0() }
        }
    }

    // MARK: Printing

    func makePrintOperation(printInfo: NSPrintInfo) -> NSPrintOperation {
        let info = printInfo.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        if info.topMargin < 36 { info.topMargin = 54 }
        if info.bottomMargin < 36 { info.bottomMargin = 54 }
        if info.leftMargin < 36 { info.leftMargin = 54 }
        if info.rightMargin < 36 { info.rightMargin = 54 }
        let operation = webView.printOperation(with: info)
        // WKWebView's print view needs a non-zero frame or nothing is printed.
        let width = max(info.paperSize.width - info.leftMargin - info.rightMargin, 100)
        let height = max(info.paperSize.height - info.topMargin - info.bottomMargin, 100)
        operation.view?.frame = NSRect(x: 0, y: 0, width: width, height: height)
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        return operation
    }

    // MARK: Messages

    fileprivate func handle(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              message.world == world,
              let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            guard message.frameInfo.request.url?.withoutFragment == schemeHandler.templateURL else { return }
            becameReady()
        case "toggleTask":
            guard let line = (body["line"] as? NSNumber)?.intValue, line > 0,
                  let checked = body["checked"] as? Bool else { return }
            onToggleTask?(line, checked)
        default:
            break
        }
    }

    /// Renders a batch of math placeholders that came near the screen (in the background; the
    /// reply holds sanitized MathML, or nothing for an invalid request).
    fileprivate func handleMath(_ message: WKScriptMessage, reply: @escaping (Any?) -> Void) {
        guard message.frameInfo.isMainFrame, message.world == world,
              let body = message.body as? [String: Any], let items = body["items"] as? [[String: Any]],
              items.count <= 300 else { return reply(NSNull()) }
        let requests: [(tex: String, display: Bool)] = items.compactMap { item in
            guard let tex = item["tex"] as? String, !tex.isEmpty, tex.count <= MarkdownPreprocessor.maxTeXLength else { return nil }
            return (tex, (item["display"] as? Bool) ?? false)
        }
        guard requests.count == items.count else { return reply(NSNull()) }
        DispatchQueue.global(qos: .userInitiated).async {
            let rendered = requests.map { ScriptEngine.shared.renderMath($0.tex, display: $0.display) }
            DispatchQueue.main.async { reply(rendered) }
        }
    }

    fileprivate func handleTable(_ message: WKScriptMessage) -> Any? {
        guard message.frameInfo.isMainFrame, message.world == world,
              let body = message.body as? [String: Any], let type = body["type"] as? String,
              let line = (body["line"] as? NSNumber)?.intValue, (1...10_000_000).contains(line) else { return nil }
        let row = (body["row"] as? NSNumber)?.intValue ?? -1
        let column = (body["col"] as? NSNumber)?.intValue ?? -1
        let cellOK = (0...100_000).contains(row) && (0...1_000).contains(column)
        switch type {
        case "cellSource" where cellOK:
            return onTableMessage?(.cellSource(line: line, row: row, column: column))
        case "setCell" where cellOK:
            guard let text = body["text"] as? String, text.count <= TableEditor.maxCellLength else { return nil }
            return onTableMessage?(.setCell(line: line, row: row, column: column, text: text))
        case "addRow":
            return onTableMessage?(.addRow(line: line))
        default:
            return nil
        }
    }

    private func perform(_ action: LinkAction) {
        if let linkActionHandler { return linkActionHandler(action) }
        switch action {
        case .openExternally(let url):
            NSWorkspace.shared.open(url)
        case .openDocument(let url):
            onOpenDocument?(url)
        case .revealInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .ignore:
            NSSound.beep()
        }
    }
}

// MARK: - Navigation

extension PreviewController: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false

        if isMainFrame, url.withoutFragment == schemeHandler.templateURL {
            // Our own page load, or an in-page anchor jump.
            return decisionHandler(.allow)
        }
        decisionHandler(.cancel)
        if navigationAction.navigationType == .linkActivated {
            perform(LinkPolicy.action(for: url))
        } else if url.isFileURL, LinkPolicy.markdownExtensions.contains(url.pathExtension.lowercased()) {
            // A markdown file dropped onto the preview.
            onOpenDocument?(url)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let ok = navigationResponse.isForMainFrame && navigationResponse.response.url?.withoutFragment == schemeHandler.templateURL
        decisionHandler(ok ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // "Open Link in New Window" etc. Never create a web view; treat as a link click.
        if let url = navigationAction.request.url { perform(LinkPolicy.action(for: url)) }
        return nil
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.cancel { _ in }
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.cancel { _ in }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reloadTemplate()
    }
}

private final class WeakReplyHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: PreviewController?
    init(_ target: PreviewController) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        replyHandler(target?.handleTable(message) ?? NSNull(), nil)
    }
}

private final class WeakMathHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: PreviewController?
    init(_ target: PreviewController) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let target else { return replyHandler(NSNull(), nil) }
        target.handleMath(message) { replyHandler($0, nil) }
    }
}

/// Images, videos and CSV files dropped on the preview are inserted into the document
/// (like dropping them on the editor) instead of being opened.
final class PreviewWebView: WKWebView {
    var onDropFiles: (([URL]) -> Void)?

    private func droppableFiles(_ info: NSDraggingInfo) -> [URL]? {
        let files = MediaImporter.fileURLs(from: info.draggingPasteboard)
        let kinds: Set<MediaImporter.Kind> = [.image, .video, .csv]
        guard onDropFiles != nil, !files.isEmpty, files.allSatisfy({ kinds.contains(MediaImporter.kind(of: $0)) }) else { return nil }
        return files
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppableFiles(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppableFiles(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let files = droppableFiles(sender) else { return super.performDragOperation(sender) }
        onDropFiles?(files)
        return true
    }
}

/// Breaks the retain cycle WKUserContentController would otherwise create.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: PreviewController?
    init(_ target: PreviewController) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message)
    }
}
