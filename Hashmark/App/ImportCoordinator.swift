import AppKit
import HashmarkCore
import UniformTypeIdentifiers

extension ImportKind {
    var contentType: UTType {
        switch self {
        case .pdf: return .pdf
        case .docx: return UTType(importedAs: "org.openxmlformats.wordprocessingml.document")
        case .doc: return UTType(importedAs: "com.microsoft.word.doc")
        case .epub: return .epub
        case .rtf: return .rtf
        case .rtfd: return .rtfd
        case .html: return .html
        case .webArchive: return .webArchive
        case .image: return .image
        }
    }
}

enum ImportRoute: Equatable {
    case convert, pages, folder, existing

    static func open(_ url: URL) -> Self {
        guard url.isFileURL else { return .existing }
        if ImportKind.isPages(url) { return .pages }
        let kind = ImportKind.kind(of: url)
        if kind == .rtfd { return .convert }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           url.pathExtension.lowercased() != "textbundle" { return .folder }
        return kind == nil ? .existing : .convert
    }

    static func drop(_ url: URL, empty: Bool, option: Bool) -> Self {
        let route = open(url)
        if route == .convert, ImportKind.kind(of: url) == .image, !empty, !option { return .existing }
        return route
    }
}

enum ImportCoordinator {
    // Bound peak memory when a whole folder's worth of documents is selected.
    private static let queue = DispatchQueue(label: "Hashmark.import", qos: .userInitiated)

    /// `Progress.isCancelled` is written from the window. A plain `Bool` behind a lock
    /// is safe to read from the import queue without hopping back to the main thread.
    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func cancel() { lock.lock(); value = true; lock.unlock() }
    }

    static func name(for filename: String) -> String {
        let safe = filename.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let stem = (safe as NSString).deletingPathExtension.drop(while: { $0 == "." })
        return (stem.isEmpty ? L10n.text("Untitled") : String(stem)) + ".md"
    }

    static func chooseFiles() {
        let panel = NSOpenPanel()
        panel.title = L10n.text("Import…")
        panel.allowedContentTypes = ImportKind.allCases.map(\.contentType)
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        panel.begin { if $0 == .OK { importFiles(panel.urls) } }
    }

    static func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count > 10 {
            let alert = NSAlert()
            alert.messageText = L10n.format("Import %lld files in separate tabs?", Int64(urls.count))
            alert.addButton(withTitle: L10n.text("Import"))
            alert.addButton(withTitle: L10n.text("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        var remaining = urls.count
        var failures: [String] = []
        for url in urls {
            start(url, display: true) { _, error in
                if let error, (error as NSError).code != NSUserCancelledError {
                    failures.append(error.localizedDescription)
                }
                remaining -= 1
                if remaining == 0, !failures.isEmpty {
                    let alert = NSAlert()
                    alert.messageText = failures.joined(separator: "\n")
                    alert.runModal()
                }
            }
        }
    }

    /// Where the Pages message goes. It never creates a window: with no document window to
    /// host the note, it is an alert, so opening a .pages file can't leave an empty tab behind.
    enum PagesNoticeTarget {
        case note(DocumentWindowController)
        case alert
    }

    static func pagesNoticeTarget(host: DocumentWindowController?) -> PagesNoticeTarget {
        host.map { .note($0) } ?? .alert
    }

    static func showPagesNote(in controller: DocumentWindowController? = nil) {
        let current = controller ?? (NSDocumentController.shared.currentDocument as? MarkdownDocument)?.mainController
        let message = ImportFailure.pagesUnsupported.recoverySuggestion!
        switch pagesNoticeTarget(host: current) {
        case .note(let host):
            host.showPasteNote(message, duration: 10)
        case .alert:
            let alert = NSAlert()
            alert.messageText = message // the default button is the system's localized OK
            alert.runModal()
        }
    }

    static func start(_ url: URL, display: Bool, completion: @escaping (MarkdownDocument?, Error?) -> Void) {
        do {
            let docs = NSDocumentController.shared
            let doc = try docs.makeUntitledDocument(ofType: "net.daringfireball.markdown") as! MarkdownDocument
            doc.importedName = name(for: url.lastPathComponent)
            doc.displayName = doc.importedName
            docs.addDocument(doc)
            doc.makeWindowControllers()
            let controller = doc.mainController!
            let progress = Progress(totalUnitCount: -1)
            let cancelled = CancelFlag()
            progress.cancellationHandler = { cancelled.cancel() }
            let title = L10n.format("Importing %@…", url.lastPathComponent)
            controller.beginImport(progress, title: title)
            if display { doc.showWindows() }
            func convert(password: String?) {
                queue.async {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let result = Importer.importFile(at: url, password: password, progress: { current, total in
                        DispatchQueue.main.async {
                            guard !cancelled.isCancelled else { return }
                            let detail = ImportKind.kind(of: url) == .epub
                                ? L10n.format("chapter %lld of %lld", Int64(current), Int64(total))
                                : L10n.format("page %lld of %lld", Int64(current), Int64(total))
                            controller.setImportStatus(title + " · " + detail)
                        }
                    }, cancel: { cancelled.isCancelled })
                    DispatchQueue.main.async {
                        guard !cancelled.isCancelled else {
                            controller.endImport()
                            doc.close()
                            return completion(nil, CocoaError(.userCancelled))
                        }
                        switch result {
                        case .success(let imported):
                            controller.endImport()
                            let text = imported.notes.contains(.noTextRecognized) && imported.markdown.isEmpty
                                ? "*" + L10n.text("No text was found in this document.") + "*" : imported.markdown
                            doc.setInitialText(text)
                            doc.updateChangeCount(.changeDone)
                            ImportTip.retire()
                            controller.showPasteNote(status(imported, url: url), duration: 8)
                            completion(doc, nil)
                        case .failure(.locked):
                            guard let window = controller.window else {
                                controller.endImport()
                                doc.close()
                                return completion(nil, CocoaError(.userCancelled))
                            }
                            if !window.isVisible { doc.showWindows() }
                            let alert = NSAlert()
                            alert.messageText = L10n.format("Enter the password for “%@”.", url.lastPathComponent)
                            let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
                            alert.accessoryView = field
                            alert.window.initialFirstResponder = field
                            alert.addButton(withTitle: L10n.text("Import"))
                            alert.addButton(withTitle: L10n.text("Cancel"))
                            alert.beginSheetModal(for: window) { response in
                                if response == .alertFirstButtonReturn, !cancelled.isCancelled {
                                    convert(password: field.stringValue)
                                } else {
                                    doc.close()
                                    completion(nil, CocoaError(.userCancelled))
                                }
                            }
                        case .failure(let failure):
                            doc.close()
                            completion(nil, error(failure, url: url))
                        }
                    }
                }
            }
            convert(password: nil)
        } catch { completion(nil, error) }
    }

    private static func status(_ result: ImportResult, url: URL) -> String {
        let type = url.pathExtension.uppercased()
        var parts = [L10n.format("Imported from %@", type)]
        for note in result.notes {
            switch note {
            case .noTextRecognized: break
            case .skippedImages(let n):
                parts.append(n == 1 ? L10n.text("1 image not included") : L10n.format("%lld images not included", Int64(n)))
            case .skippedChapters(let n):
                parts.append(n == 1 ? L10n.text("1 chapter couldn’t be read") : L10n.format("%lld chapters couldn’t be read", Int64(n)))
            case .truncatedAtChapter(let n): parts.append(L10n.format("Imported the first %lld chapters", Int64(n)))
            case .truncatedAtPage(let n): parts.append(L10n.format("Imported the first %lld pages", Int64(n)))
            }
        }
        return parts.joined(separator: " · ")
    }

    private static func error(_ failure: ImportFailure, url: URL) -> Error {
        let reason: String
        switch failure {
        case .cancelled: return CocoaError(.userCancelled)
        case .unsupported: reason = L10n.text("Hashmark can’t import this file.")
        case .locked, .encrypted: reason = L10n.text("The file is password-protected.")
        case .drm: reason = L10n.text("Hashmark can only import books without copy protection (DRM).")
        case .tooLarge, .zipBomb, .zipLimits: reason = L10n.text("The file exceeds the import limits.")
        case .corrupt: reason = L10n.format("This isn’t a readable %@ document.", url.pathExtension.uppercased())
        case .empty: reason = L10n.text("The file has no readable content.")
        case .pagesUnsupported: reason = failure.recoverySuggestion!
        case .recognitionFailed: reason = L10n.text("Text recognition failed.")
        }
        return NSError(domain: "Hashmark.Import", code: 1, userInfo: [
            NSLocalizedDescriptionKey: L10n.format("Couldn’t import “%1$@”. %2$@", url.lastPathComponent, reason)
        ])
    }
}

extension DocumentWindowController {
    /// Use the destination's ordinary insertion behavior for media in a mixed drop.
    /// Returning false leaves native text and Markdown drags with their original responder.
    func handleImportDrop(_ board: NSPasteboard, preview: Bool, insert: ([URL]) -> Void) -> Bool {
        let files = MediaImporter.fileURLs(from: board)
        if files.isEmpty {
            guard let link = board.string(forType: .URL), let scheme = URL(string: link)?.scheme?.lowercased(),
                  ["http", "https"].contains(scheme) else { return false }
            showPasteNote(L10n.text("Hashmark doesn’t download web pages. Select the page and paste, or save it as a Web Archive."), duration: 10)
            return true
        }
        var imports: [URL] = []
        var media: [URL] = []
        var native: [URL] = []
        var handled = false
        let option = NSEvent.modifierFlags.contains(.option)
        for url in files {
            switch ImportRoute.drop(url, empty: isEmptyForImport, option: option) {
            case .convert: imports.append(url)
            case .pages: ImportCoordinator.showPagesNote(in: self)
            case .folder: FolderOpener.open(url) { _ in }
            case .existing:
                let kind = MediaImporter.kind(of: url)
                if (preview && kind == .markdown) || url.pathExtension.lowercased() == "txt" {
                    native.append(url)
                    continue
                } else if kind != .other {
                    media.append(url)
                } else {
                    showPasteNote(L10n.text("Hashmark can’t import this file."), duration: 6)
                }
            }
            handled = true
        }
        guard handled else { return false }
        for url in native {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
        if !media.isEmpty, textView.isEditable { insert(media) }
        ImportCoordinator.importFiles(imports)
        return true
    }
}

final class DocumentDropView: NSView {
    weak var controller: DocumentWindowController?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let controller else { return false }
        return controller.handleImportDrop(sender.draggingPasteboard, preview: false, insert: controller.textView.insertFiles)
    }
}
