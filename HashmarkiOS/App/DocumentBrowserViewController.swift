import UIKit
import UniformTypeIdentifiers

/// The first screen: Markdown files in Files, iCloud Drive and other providers.
final class DocumentBrowserViewController: UIDocumentBrowserViewController, UIDocumentBrowserViewControllerDelegate {
    static let markdownType = UTType("net.daringfireball.markdown") ?? UTType(importedAs: "net.daringfireball.markdown")

    init() {
        super.init(forOpening: [Self.markdownType])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        allowsDocumentCreation = false
        allowsPickingMultipleItems = false
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didPickDocumentsAt documentURLs: [URL]) {
        if let url = documentURLs.first { presentDocument(at: url) }
    }

    /// Opens `url` in a reader, closing any reader already open.
    func presentDocument(at url: URL, animated: Bool = true) {
        let show = {
            let document = ReaderSplitViewController(document: MarkdownFileDocument(fileURL: url))
            document.modalPresentationStyle = .fullScreen
            self.present(document, animated: animated)
        }
        if presentedViewController != nil { dismiss(animated: false, completion: show) } else { show() }
    }

    func showOpenError(_ error: Error?) {
        let alert = UIAlertController(title: L10n.text("The document couldn’t be opened."),
                                      message: error?.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.text("OK"), style: .default))
        (presentedViewController ?? self).present(alert, animated: true)
    }
}
