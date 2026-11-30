import AppKit
import HashmarkCore

/// Answers the `hashmark` command (HashmarkCLI): opens files, folders and piped input it sends,
/// and for `--wait` tells it when those documents' windows have closed. Requests arrive as
/// distributed notifications addressed to this process (see `CLIChannel`).
final class CLIServer: NSObject {
    static let shared = CLIServer()

    /// Documents a waiting `hashmark --wait` is waiting on, by its token.
    private var waiting: [String: [ObjectIdentifier]] = [:]
    private var handled = Set<String>()
    /// Whether the current request brings the app to the front.
    private var activates = true

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(received(_:)), name: CLIChannel.requestName(processIdentifier: getpid()),
            object: nil, suspensionBehavior: .deliverImmediately)
    }

    @objc private func received(_ note: Notification) {
        guard let info = note.userInfo, let token = info[CLIChannel.Key.token] as? String,
              !token.isEmpty, token.count <= 64 else { return }
        // The tool repeats a request until it's acknowledged: act on it once.
        guard handled.insert(token).inserted else { return }
        let wait = info[CLIChannel.Key.wait] as? Bool ?? false
        activates = info[CLIChannel.Key.activate] as? Bool ?? true
        switch info[CLIChannel.Key.action] as? String {
        case "untitled":
            guard let path = info[CLIChannel.Key.file] as? String else { return acknowledge(token, error: "nothing to open") }
            openUntitled(fromSpooledFile: URL(fileURLWithPath: path), token: token, wait: wait)
        case "open":
            let paths = info[CLIChannel.Key.paths] as? [String] ?? []
            open(paths.map { URL(fileURLWithPath: $0) }, token: token, wait: wait)
        default:
            acknowledge(token, error: "unknown request")
        }
    }

    private func open(_ urls: [URL], token: String, wait: Bool) {
        if activates { NSApp.activate() }
        guard !urls.isEmpty else {
            // `hashmark` alone: bring the app forward (with a new document if nothing is open).
            if NSDocumentController.shared.documents.isEmpty {
                _ = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            }
            acknowledge(token)
            if wait { closed(token) }
            return
        }
        var remaining = urls.count
        var opened: [NSDocument] = []
        var errors: [String] = []
        func done() {
            remaining -= 1
            guard remaining == 0 else { return }
            if wait { self.wait(token, on: opened) }
            acknowledge(token, error: errors.isEmpty ? nil : errors.joined(separator: "\n"))
        }
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                FolderOpener.open(url) { document in
                    if let document { opened.append(document) }
                    done()
                }
            } else {
                NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
                    if let document { opened.append(document) }
                    if let error { errors.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                    done()
                }
            }
        }
    }

    private func openUntitled(fromSpooledFile file: URL, token: String, wait: Bool) {
        // Only files the tool spooled, read once and deleted.
        guard CLIChannel.isSpooledFile(file), let data = FileManager.default.contents(atPath: file.path) else {
            return acknowledge(token, error: "can't read the piped input")
        }
        try? FileManager.default.removeItem(at: file)
        let text = (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
        if activates { NSApp.activate() }
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            (document as? MarkdownDocument)?.setInitialText(text)
            if wait { self.wait(token, on: [document]) }
            acknowledge(token)
        } catch {
            acknowledge(token, error: error.localizedDescription)
        }
    }

    private func wait(_ token: String, on documents: [NSDocument]) {
        guard !documents.isEmpty else { return closed(token) }
        waiting[token] = documents.map(ObjectIdentifier.init)
    }

    /// Called as a document closes (MarkdownDocument.close).
    func documentDidClose(_ document: NSDocument) {
        let id = ObjectIdentifier(document)
        for (token, documents) in waiting where documents.contains(id) {
            let rest = documents.filter { $0 != id }
            if rest.isEmpty {
                waiting[token] = nil
                closed(token)
            } else {
                waiting[token] = rest
            }
        }
    }

    private func acknowledge(_ token: String, error: String? = nil) {
        var info: [String: Any] = [:]
        if let error { info[CLIChannel.Key.error] = error }
        DistributedNotificationCenter.default().postNotificationName(
            CLIChannel.acknowledgementName(token: token), object: nil, userInfo: info, deliverImmediately: true)
    }

    private func closed(_ token: String) {
        DistributedNotificationCenter.default().postNotificationName(
            CLIChannel.closedName(token: token), object: nil, userInfo: nil, deliverImmediately: true)
    }
}
