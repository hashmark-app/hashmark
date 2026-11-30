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
        addWindowController(DocumentWindowController())
        OpenTrace.mark("window controller created")
    }

    /// Called by the editor; change counting is handled by the undo manager.
    func editorDidChangeText(_ newText: String) {
        text = newText
    }

    /// Replaces the whole text programmatically (e.g. sample document).
    func setInitialText(_ newText: String) {
        text = newText
        mainController?.documentTextWasReplaced()
    }

    // MARK: Reading & writing

    override func data(ofType typeName: String) throws -> Data {
        if Thread.isMainThread { mainController?.commitEditing() }
        let snapshot = text
        writeLog.record(snapshot)
        return Data(snapshot.utf8)
    }

    /// External changes are handled by the window's LiveReloadController (fast, keeps
    /// the cursor, asks about conflicts) instead of NSDocument's silent revert.
    override func presentedItemDidChange() {}

    override func read(from data: Data, ofType typeName: String) throws {
        OpenTrace.mark("read")
        let decoded = try Self.decode(data)
        text = decoded
        ScriptEngine.shared.prewarmInBackground(ifNeededFor: decoded)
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
        guard controller.printsFromPDF else { return controller.flushRender(ready) }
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
    }
}
