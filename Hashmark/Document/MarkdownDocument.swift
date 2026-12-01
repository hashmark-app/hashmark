import AppKit
import PDFKit
import HashmarkCore

final class MarkdownDocument: NSDocument {
    /// The document's markdown source. The window's text view is the live copy
    /// while editing; it pushes every change here.
    private(set) var text: String = ""
    /// Texts recently handed to NSDocument for saving (any thread); seeing one of
    /// them on disk means the change is our own save, not another app's.
    let writeLog = WriteLog()

    override class var autosavesInPlace: Bool { true }
    override class func canConcurrentlyReadDocuments(ofType typeName: String) -> Bool { true }
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool { true }

    var mainController: DocumentWindowController? {
        windowControllers.first as? DocumentWindowController
    }

    override func makeWindowControllers() {
        OpenTrace.mark("makeWindowControllers")
        addWindowController(WindowPool.take())
        OpenTrace.mark("window controller created")
    }

    /// The render started when the file was read, for the window's first render (`takeEarlyRender`).
    private var earlyRender: StagedRender?

    /// The editor's indexes of the text as read, built in the background (see `takeEarlyIndexes`).
    private var earlyIndexes: EditorIndexes?

    /// The editor's code-block and line indexes of the text as read, if they're built by now
    /// and it's still the document's text; taken once.
    func takeEarlyIndexes() -> (CodeBlockIndex, LineIndex)? {
        defer { earlyIndexes = nil }
        return earlyIndexes?.ready
    }

    /// A large document's text, put into a text storage in the background (see `takeEarlyTextStorage`).
    private var earlyTextStorage: EarlyTextStorage?

    /// The editor's text storage holding the text as read, with the editor's base attributes,
    /// if it's built by now and it's still the document's text; taken once.
    func takeEarlyTextStorage() -> NSTextStorage? {
        defer { earlyTextStorage = nil }
        return earlyTextStorage?.ready
    }

    /// The render of the text as read, if it's still the document's text; taken once.
    func takeEarlyRender() -> StagedRender? {
        defer { earlyRender = nil }
        return earlyRender
    }

    /// Called by the editor; change counting is handled by the undo manager.
    func editorDidChangeText(_ newText: String) {
        text = newText
        earlyRender = nil
        earlyIndexes = nil
        earlyTextStorage = nil
    }

    /// Replaces the whole text programmatically (e.g. sample document).
    func setInitialText(_ newText: String) {
        text = newText
        earlyRender = nil
        earlyIndexes = nil
        earlyTextStorage = nil
        mainController?.documentTextWasReplaced()
    }

    // MARK: Reading & writing

    /// Saving keeps a file's own name: COMMIT_EDITMSG, README or notes.txt opened as Markdown
    /// stays as it is (NSDocument would add ".md", and git then couldn't find its message).
    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        if let url = fileURL, saveOperation == .saveOperation || saveOperation == .autosaveInPlaceOperation {
            return url.pathExtension.isEmpty ? nil : url.pathExtension
        }
        return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
    }

    override func data(ofType typeName: String) throws -> Data {
        if Thread.isMainThread { mainController?.commitEditing() }
        let snapshot = text
        writeLog.record(snapshot)
        return Data(snapshot.utf8)
    }

    /// External changes are handled by the window's LiveReloadController (fast, keeps
    /// the cursor, asks about conflicts) instead of NSDocument's silent revert.
    override func presentedItemDidChange() {}

    /// Reads the file in one go. (NSDocument maps it into memory, and touching a freshly copied
    /// 10 MB file page by page took ~20 ms; one read takes ~4 ms.)
    override func read(from url: URL, ofType typeName: String) throws {
        try read(from: Data(contentsOf: url), ofType: typeName)
    }

    override func read(from data: Data, ofType typeName: String) throws {
        OpenTrace.mark("read")
        let t0 = CFAbsoluteTimeGetCurrent()
        let bytes = data.count
        let decoded = try Self.decode(data)
        OpenTrace.mark(String(format: "decoded (%.1f ms, %d bytes, main=%d)", (CFAbsoluteTimeGetCurrent() - t0) * 1000, bytes, Thread.isMainThread ? 1 : 0))
        text = decoded
        ScriptEngine.shared.prewarmInBackground(ifNeededFor: decoded)
        MermaidRenderer.prepareScript(ifNeededFor: decoded)
        // Opening (no window yet): start rendering now, while the window is built.
        if windowControllers.isEmpty {
            earlyRender = StagedRender(source: decoded, options: DocumentWindowController.previewRenderOptions)
            earlyIndexes = EditorIndexes(text: decoded)
            if bytes >= EarlyTextStorage.threshold { earlyTextStorage = EarlyTextStorage(text: decoded) }
        }
        if Thread.isMainThread {
            // Revert / external change: refresh the open window.
            mainController?.documentTextWasReplaced()
        }
    }

    static func decode(_ data: Data) throws -> String {
        try TextDecoding.decode(data)
    }

    // MARK: Printing

    /// For a large document, the PDF it prints from (made in parts, as Export as PDF makes it).
    private var printPDF: URL?

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let controller = mainController else { throw CocoaError(.featureUnsupported) }
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        if let url = printPDF, let pdf = PDFDocument(url: url),
           let operation = pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: false) {
            operation.jobTitle = displayName
            // Thousands of pages take a while to spool: keep the window responsive meanwhile.
            operation.canSpawnSeparateThread = true
            return operation
        }
        let operation = controller.preview.makePrintOperation(printInfo: info)
        operation.jobTitle = displayName
        return operation
    }

    override func printDocument(_ sender: Any?) {
        preparePrint { [weak self] in
            self?.print(withSettings: [:], showPrintPanel: true, delegate: nil, didPrint: nil, contextInfo: nil)
        }
    }

    /// Gets what `printOperation(withSettings:)` prints ready, then calls `ready` (not if cancelled).
    /// A normal document: the preview, showing the latest text. A large one: WebKit takes
    /// minutes to print a very large page in one job (24 minutes for 10 MB), so it's first
    /// made into a PDF in parts, with progress in the status bar; the print panel follows.
    func preparePrint(_ ready: @escaping () -> Void) {
        guard let controller = mainController else { return ready() }
        if let old = printPDF { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        printPDF = nil
        guard controller.printsFromPDF else {
            return controller.flushRender { controller.preview.whenMathFontsLoaded(ready) }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Hashmark-Print-\(UUID().uuidString)")
        let url = folder.appendingPathComponent(((displayName as NSString).deletingPathExtension) + ".pdf")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { presentError(error); return }
        controller.makePDF(to: url, message: "Preparing “\(displayName)” for printing…") { [weak self] ok in
            guard let self, ok else { return }
            self.printPDF = url
            ready()
        }
    }

    override func close() {
        if let old = printPDF { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
        super.close()
        CLIServer.shared.documentDidClose(self) // `hashmark --wait` waiting on it
    }
}

/// The editor's code-block and line indexes of a document's text, built in the background as
/// soon as the file is read, so a very large document's window doesn't wait for them.
final class EditorIndexes: @unchecked Sendable {
    private let lock = NSLock()
    private var value: (CodeBlockIndex, LineIndex)?

    init(text: String) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ns = text as NSString
            let built = (CodeBlockIndex(scanning: ns), LineIndex(scanning: ns))
            lock.withLock { value = built }
        }
    }

    /// The indexes, if they're built yet.
    var ready: (CodeBlockIndex, LineIndex)? { lock.withLock { value } }
}

/// A large document's text in a text storage, built in the background as soon as the file is
/// read: putting megabytes into the editor's own storage took the window ~3 ms per MB. The
/// window swaps this one in instead.
final class EarlyTextStorage: @unchecked Sendable {
    /// Smaller documents go straight into the editor (swapping a storage in has a fixed cost
    /// of ~15 ms, more than putting a few MB in directly).
    static let threshold = 4_000_000
    private let lock = NSLock()
    private var value: NSTextStorage?

    init(text: String) {
        // The editor's base attributes for the window's view mode (as `applyLiveStyling` sets them).
        let size = AppSettings.fontSize
        let font = ViewMode.stored == .live ? NSFont.systemFont(ofSize: size + 2) : NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let storage = NSTextStorage(string: text, attributes: [.font: font, .foregroundColor: NSColor.textColor])
            lock.withLock { value = storage }
        }
    }

    var ready: NSTextStorage? { lock.withLock { value } }
}
