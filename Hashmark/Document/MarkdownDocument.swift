import AppKit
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

    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        guard let controller = mainController else { throw CocoaError(.featureUnsupported) }
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        let operation = controller.preview.makePrintOperation(printInfo: info)
        operation.jobTitle = displayName
        return operation
    }

    override func printDocument(_ sender: Any?) {
        guard let controller = mainController else { return super.printDocument(sender) }
        // Make sure the preview shows the latest text before printing it.
        controller.flushRender { [weak self] in
            guard let self else { return }
            self.print(withSettings: [:], showPrintPanel: true, delegate: nil, didPrint: nil, contextInfo: nil)
        }
    }
}
