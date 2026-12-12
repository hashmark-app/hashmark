import HashmarkCore
import UIKit
import UniformTypeIdentifiers
import WebKit

/// One document, rendered. Page JavaScript is off; the page can load nothing from the network
/// unless remote images are turned on (its Content-Security-Policy), and links open outside.
final class ReaderViewController: UIViewController, WKNavigationDelegate, UIDocumentPickerDelegate {
    let document: MarkdownFileDocument
    private let schemeHandler = PreviewSchemeHandler()
    private(set) var webView: WKWebView!
    private(set) var rendered: RenderedMarkdown?
    private var renderGeneration = 0
    private var pendingScrollY: Double?
    private lazy var outlineItem = UIBarButtonItem(image: UIImage(systemName: "list.bullet.indent"), style: .plain,
                                                   target: self, action: #selector(showOutline))

    /// The headings changed (the sidebar on iPad shows them).
    var headingsChanged: (([OutlineHeading]) -> Void)?
    /// Tests: called each time a page has finished loading.
    var onPageLoaded: (() -> Void)?
    private(set) var pagesLoaded = 0

    init(document: MarkdownFileDocument) {
        self.document = document
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        // As Files shows it: "Notes", not "Notes.md". (localizedName is empty until the document opens.)
        title = document.fileURL.deletingPathExtension().lastPathComponent
        navigationItem.style = .editor // a document's title, at the leading edge (shown on iPad too)

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: PreviewTemplate.scheme)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.dataDetectorTypes = []
        configuration.preferences.isTextInteractionEnabled = true
        configuration.userContentController.addUserScript(WKUserScript(
            source: MathSpeech.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .systemBackground
        webView.accessibilityIdentifier = "reader.page"
        view.addSubview(webView)

        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.close() })
        close.accessibilityLabel = L10n.text("Close Document")
        navigationItem.leftBarButtonItem = close
        outlineItem.accessibilityLabel = L10n.text("Outline")
        outlineItem.accessibilityIdentifier = "reader.outline"
        outlineItem.isEnabled = false
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.menuItems() ?? []) },
        ]))
        more.accessibilityLabel = L10n.text("More")
        navigationItem.rightBarButtonItems = [more, outlineItem]

        NotificationCenter.default.addObserver(self, selector: #selector(diagramsRendered),
                                               name: .diagramsRendered, object: nil)
        document.open { [weak self] success in
            guard let self else { return }
            if success {
                if !self.document.localizedName.isEmpty { self.title = self.document.localizedName }
                self.render()
            } else {
                self.failedToOpen()
            }
        }
    }

    private func menuItems() -> [UIMenuElement] {
        // No symbol image: the menu exposes it as its own image and speaks the name "photo".
        let remote = UIAction(title: L10n.text("Load Remote Images"),
                              state: ReaderSettings.loadsRemoteImages ? .on : .off) { [weak self] _ in
            self?.setLoadsRemoteImages(!ReaderSettings.loadsRemoteImages)
        }
        remote.accessibilityHint = L10n.text("Images from the web load only when this is on.")
        return [remote]
    }

    /// Turns Load Remote Images on or off; the page reloads where it was.
    func setLoadsRemoteImages(_ on: Bool) {
        ReaderSettings.loadsRemoteImages = on
        loadPage()
    }

    // MARK: Rendering

    /// Renders the document in the background, then draws any diagrams and renders again.
    private func render() {
        renderGeneration += 1
        let generation = renderGeneration
        let text = document.text
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let rendered = ReaderPage.render(text)
            DispatchQueue.main.async {
                guard let self, generation == self.renderGeneration else { return }
                self.show(rendered)
                if !rendered.pendingDiagrams.isEmpty { MermaidRenderer.shared.render(rendered.pendingDiagrams) }
            }
        }
    }

    private func show(_ rendered: RenderedMarkdown) {
        self.rendered = rendered
        outlineItem.isEnabled = !rendered.headings.isEmpty
        headingsChanged?(rendered.headings)
        loadPage()
    }

    @objc private func diagramsRendered() {
        guard let rendered, !rendered.pendingDiagrams.isEmpty, MermaidRenderer.shared.isIdle else { return }
        render()
    }

    /// Loads the page for the latest rendering. When one is showing already (a setting changed,
    /// diagrams finished, WebKit's process restarted), the new page opens where the reader was.
    private func loadPage() {
        guard let rendered else { return }
        if waitingForPosition { return } // that answer loads the latest rendering
        if pagesLoaded > 0, pendingScrollY == nil {
            waitingForPosition = true
            // Ask the page where it is, and load the next page only once it has answered: loading
            // straight away could finish first, restore the scroll view's lagging offset (often 0)
            // and drop the page's answer.
            keepPosition { [weak self] in
                self?.waitingForPosition = false
                self?.startLoad()
            }
            return
        }
        startLoad()
    }

    private func startLoad() {
        guard let rendered else { return }
        let folder = document.fileURL.deletingLastPathComponent()
        schemeHandler.setDocumentDirectory(folder)
        schemeHandler.allowRemoteImages = ReaderSettings.loadsRemoteImages
        schemeHandler.themeCSS = ReaderPage.css + MathSpeech.css
        needsFolderAccess = FolderAccess.referencesLocalFiles(document.text) && !FolderAccess.canRead(folder)
        schemeHandler.body = (needsFolderAccess ? ReaderPage.folderNote(folderName: folder.lastPathComponent) : "")
            + ReaderPage.body(of: rendered)
        webView.load(URLRequest(url: schemeHandler.templateURL))
    }

    /// Remembers where the page showing is scrolled, for the next page to open there. The page
    /// says (asked before the next load, so the old page answers): the scroll view can lag a
    /// scroll made in the page (an outline jump). The scroll view's own offset stands in until
    /// then, and when the page's process has gone.
    private func keepPosition(then next: @escaping () -> Void) {
        pendingScrollY = pageScrollY
        positionRequest += 1
        let request = positionRequest
        var answered = false
        let finish: (Double?) -> Void = { [weak self] y in
            guard let self, !answered, request == self.positionRequest else { return }
            answered = true
            if let y, self.pendingScrollY != nil { self.pendingScrollY = y }
            next()
        }
        webView.evaluateJavaScript("window.scrollY", in: nil, in: .defaultClient) { result in
            finish((try? result.get()) as? Double)
        }
        // The page's process may be gone and never answer: go on with the scroll view's offset.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finish(nil) }
    }
    private var positionRequest = 0
    private var waitingForPosition = false

    /// How far the page is scrolled, in page points (its window.scrollY), from the scroll view.
    private var pageScrollY: Double {
        let scrollView = webView.scrollView
        return max(0, Double((scrollView.contentOffset.y + scrollView.adjustedContentInset.top) / max(scrollView.zoomScale, 0.01)))
    }

    // MARK: Folder access

    /// The document points at files beside it that the reader can't read (the page says so).
    private(set) var needsFolderAccess = false

    /// The folder picker last asked for (tests).
    private(set) weak var folderPicker: UIDocumentPickerViewController?

    /// The folder note's link: the folder picker, opened at the document's folder.
    func askForFolderAccess() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.directoryURL = document.fileURL.deletingLastPathComponent()
        picker.delegate = self
        folderPicker = picker
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let chosen = urls.first else { return }
        FolderAccess.remember(chosen)
        loadPage() // where the reader was; the note stays if the folder chosen isn't the note's
    }

    // MARK: Outline

    /// iPad: the sidebar. iPhone (or no room for a sidebar): a full-height sheet, since a
    /// half-height one leaves page text showing that VoiceOver can't reach.
    @objc private func showOutline() {
        guard let headings = rendered?.headings, !headings.isEmpty else { return }
        if let split = splitViewController as? ReaderSplitViewController, split.toggleSidebar() { return }
        let outline = OutlineViewController(headings: headings, showsDoneButton: true) { [weak self] heading in
            self?.dismiss(animated: true)
            self?.scroll(to: heading)
        }
        let navigation = UINavigationController(rootViewController: outline)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.large()]
        present(navigation, animated: true)
    }

    func scroll(to heading: OutlineHeading) {
        let selector = heading.anchor.isEmpty ? "[data-sourcepos^=\"\(heading.line):\"]" : "#" + heading.anchor
        let script = "const e = document.querySelector(selector); if (e) e.scrollIntoView({block: 'start'}); return !!e;"
        webView.callAsyncJavaScript(script, arguments: ["selector": selector], in: nil, in: .defaultClient) { _ in }
    }

    // MARK: Closing

    private func close() {
        document.close(completionHandler: nil)
        dismiss(animated: true)
    }

    private func failedToOpen() {
        let alert = UIAlertController(title: L10n.text("The document couldn’t be opened."),
                                      message: L10n.text("It may not be a text file, or it’s no longer available."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.text("OK"), style: .default) { [weak self] _ in self?.dismiss(animated: true) })
        present(alert, animated: true)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        switch ReaderPage.action(for: navigationAction.request.url, pageURL: schemeHandler.templateURL,
                                 isTap: navigationAction.navigationType == .linkActivated) {
        case .load: decisionHandler(.allow)
        case .openOutside(let url):
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
        case .allowFolderAccess:
            decisionHandler(.cancel)
            askForFolderAccess()
        case .ignore: decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let y = pendingScrollY {
            pendingScrollY = nil
            restoreScroll(to: y, attempt: 0)
        }
        if let anchor = TestHooks.scrollAnchor, let heading = rendered?.headings.first(where: { $0.anchor == anchor }) {
            scroll(to: heading)
        }
        pagesLoaded += 1
        onPageLoaded?()
    }

    /// Scrolls the new page to where the reader was. Right after didFinish the page can still be
    /// too short to scroll that far (layout pending), and scrollTo would stop at the top; try again
    /// for up to about two seconds until the page reaches the position.
    private func restoreScroll(to y: Double, attempt: Int) {
        webView.evaluateJavaScript("window.scrollTo(0, \(y)); return window.scrollY", in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            let got = (try? result.get()) as? Double ?? 0
            if abs(got - y) > 2, attempt < 20 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.restoreScroll(to: y, attempt: attempt + 1)
                }
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loadPage()
    }
}
