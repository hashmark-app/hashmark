import AppKit
import WebKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Hashmark 1.2 end to end, inside the built app: real document windows, the real main menu's
/// items sent down the window's responder chain (as a click on the menu does), the general
/// clipboard, and File ▸ Import's own code path. CI runs this suite in a step of its own.
///
/// Every flow is snapshotted in the light and the dark appearance. The PNGs are kept in the
/// result bundle as attachments (named e2e-<flow>-<light|dark>.png); CI exports them and uploads
/// them as the `screenshots` artifact. A copy also goes to the test host's temporary folder
/// (`e2e-screenshots`), since the sandboxed host can't write anywhere else.
///
/// The general clipboard is saved before each test and put back after it.
final class EndToEndTests: XCTestCase {

    // MARK: Setup

    private var savedClipboard: [[NSPasteboard.PasteboardType: Data]] = []
    private var documentsBefore: Set<ObjectIdentifier> = []
    private var savedAppearance: NSAppearance?
    private var savedViewMode: ViewMode = .split

    override func setUpWithError() throws {
        let board = NSPasteboard.general
        savedClipboard = (board.pasteboardItems ?? []).map { item in
            var flavors: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { flavors[type] = item.data(forType: type) }
            return flavors
        }
        documentsBefore = Set(NSDocumentController.shared.documents.map(ObjectIdentifier.init))
        savedAppearance = NSApp.appearance
        // Split view, so the screenshots show the editor and the rendered preview side by side.
        savedViewMode = ViewMode.stored
        ViewMode.stored = .split
        XCTAssertNotNil(NSApp.mainMenu, "the app's main menu is installed")
    }

    override func tearDownWithError() throws {
        NSApp.appearance = savedAppearance
        ViewMode.stored = savedViewMode
        for document in NSDocumentController.shared.documents where !documentsBefore.contains(ObjectIdentifier(document)) {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        let board = NSPasteboard.general
        board.clearContents()
        let items = savedClipboard.map { flavors -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in flavors { item.setData(data, forType: type) }
            return item
        }
        if !items.isEmpty { board.writeObjects(items) }
    }

    // MARK: Paste

    /// Edit ▸ Paste of a Google Docs clipboard (HTML next to flat plain text): the HTML becomes
    /// Markdown, "Converted to Markdown · Undo" shows, and its Undo puts the plain text back.
    func testPasteConvertsRichTextAndOffersUndo() throws {
        let controller = try openUntitled()
        let window = try XCTUnwrap(controller.window)
        let plain = "Project Plan\nGoal: ship in Q1.\nDesign review\nBuild"
        setClipboard(html: """
        <meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1a2b3c"><h1 dir="ltr"><span style="font-size:20pt;font-weight:400;">Project Plan</span></h1><p dir="ltr"><span style="font-weight:700;">Goal:</span><span> ship in Q1.</span></p><ul><li dir="ltr"><p dir="ltr" role="presentation"><span>Design review</span></p></li><li dir="ltr"><p dir="ltr" role="presentation"><span>Build</span></p></li></ul></b>
        """, plain: plain)

        let paste = try menuItem(#selector(NSText.paste(_:)))
        XCTAssertEqual(paste.keyEquivalent, "v")
        XCTAssertTrue(window.makeFirstResponder(controller.textView))
        XCTAssertTrue(send(paste, in: window), "Edit ▸ Paste reaches the editor")

        let text = controller.textView.string
        XCTAssertTrue(text.contains("# Project Plan"), text)
        XCTAssertTrue(text.contains("**Goal:**"), text)
        XCTAssertTrue(text.contains("- Design review"), text)
        XCTAssertFalse(text.contains("docs-internal-guid"), text)
        let note = try XCTUnwrap(controller.pasteNote, "the paste note shows")
        XCTAssertTrue(waitForLabel(L10n.text("Converted to Markdown"), in: window))
        XCTAssertNotNil(note.undoButton)
        try snapshots(controller, "paste-converted-note")

        note.undoButton?.performClick(nil)
        // (The line break after the pasted block is insertBlock's padding, which Undo keeps.)
        XCTAssertEqual(controller.textView.string.trimmingCharacters(in: .newlines), plain, "Undo pastes the plain text instead")
        XCTAssertNil(controller.pasteNote)
    }

    /// A clipboard whose plain text is already Markdown pastes as is, with no note.
    func testPasteOfMarkdownPlainTextKeepsIt() throws {
        let controller = try openUntitled()
        let window = try XCTUnwrap(controller.window)
        let markdown = "## Meeting notes\n\n- Decide on launch date\n- Assign owners\n"
        setClipboard(html: "<h2>Meeting notes</h2><ul><li>Decide on launch date</li><li>Assign owners</li></ul>", plain: markdown)
        XCTAssertTrue(window.makeFirstResponder(controller.textView))
        XCTAssertTrue(send(try menuItem(#selector(NSText.paste(_:))), in: window))
        XCTAssertEqual(controller.textView.string, markdown)
        XCTAssertNil(controller.pasteNote)
    }

    // MARK: Copy As and Copy for AI

    /// Edit ▸ Copy As ▸ Rich Text: one clipboard item with HTML, RTF and the Markdown source.
    func testCopyAsRichText() throws {
        let (_, controller) = try openFile(Self.sample)
        let window = try XCTUnwrap(controller.window)
        let item = try menuItem(#selector(DocumentWindowController.copyAsRichText(_:)))
        XCTAssertEqual(item.keyEquivalent, "c")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option, .shift])
        XCTAssertEqual(item.parent?.title, L10n.text("Copy As"), "in Edit ▸ Copy As")
        XCTAssertTrue(send(item, in: window))

        let items = try XCTUnwrap(NSPasteboard.general.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        let copied = try XCTUnwrap(items.first)
        XCTAssertEqual(copied.string(forType: .string), Self.sample)
        let html = try XCTUnwrap(copied.string(forType: .html))
        XCTAssertTrue(html.contains("<h1"), html)
        XCTAssertTrue(html.contains("<table"), html)
        let rtf = try XCTUnwrap(copied.data(forType: .rtf))
        let attributed = try XCTUnwrap(NSAttributedString(rtf: rtf, documentAttributes: nil))
        XCTAssertTrue(attributed.string.contains("Release plan"), attributed.string)
        XCTAssertTrue(waitForLabel(L10n.text("Copied the whole document as Rich Text"), in: window))
        try snapshots(controller, "copy-as-rich-text")

        // Edit ▸ Copy As ▸ HTML: the HTML source as text.
        XCTAssertTrue(send(try menuItem(#selector(DocumentWindowController.copyAsHTML(_:))), in: window))
        XCTAssertTrue(NSPasteboard.general.string(forType: .string)?.contains("<h1") == true)
        XCTAssertTrue(waitForLabel(L10n.text("Copied the whole document as HTML"), in: window))
    }

    /// Edit ▸ Copy for AI: the Markdown as plain text, and the character and token counts.
    func testCopyForAI() throws {
        let (_, controller) = try openFile(Self.sample)
        let window = try XCTUnwrap(controller.window)
        let item = try menuItem(#selector(DocumentWindowController.copyForAI(_:)))
        XCTAssertEqual(item.keyEquivalent, "a")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertTrue(send(item, in: window))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), Self.sample)
        let estimate = TokenEstimate(Self.sample)
        let expected = L10n.format("Copied for AI · %@ characters · about %@ tokens",
                                   estimate.characters.formatted(), estimate.approximateTokens.formatted())
        XCTAssertTrue(waitForLabel(expected, in: window), expected)
        try snapshots(controller, "copy-for-ai")

        // With a selection, only the selection is copied.
        let range = (Self.sample as NSString).range(of: "## Steps")
        controller.textView.setSelectedRange(range)
        XCTAssertTrue(send(item, in: window))
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "## Steps")
    }

    // MARK: New from Clipboard

    /// File ▸ New from Clipboard: a new untitled tab with the clipboard converted to Markdown.
    func testNewFromClipboard() throws {
        setClipboard(html: "<h2>Launch checklist</h2><ol><li>Write the notes</li><li>Tag the build</li></ol><p>Ask <a href=\"https://example.com/team\">the team</a>.</p>",
                     plain: "Launch checklist\nWrite the notes\nTag the build\nAsk the team.")
        let item = try menuItem(#selector(AppDelegate.newFromClipboard(_:)))
        XCTAssertEqual(item.keyEquivalent, "n")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option])
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let document = try XCTUnwrap(waitForNewDocument(), "a new tab opened")
        XCTAssertTrue(document.text.contains("## Launch checklist"), document.text)
        XCTAssertTrue(document.text.contains("1. Write the notes"), document.text)
        XCTAssertTrue(document.text.contains("[the team](https://example.com/team)"), document.text)
        XCTAssertNil(document.fileURL)
        XCTAssertTrue(document.isDocumentEdited, "closing it asks to save")
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))
        try snapshots(controller, "new-from-clipboard")
    }

    // MARK: Import

    /// File ▸ Import of a PDF: a new tab named
    /// after the file shows progress, then the Markdown with headings and paragraphs.
    func testImportPDF() throws {
        let url = try fixture("Quarterly report.pdf", makeTextPDF(pages: [[
            (.heading, "Quarterly report"),
            (.body, "Revenue grew in every region this quarter."),
            (.heading, "Next steps"),
            (.body, "Hire two engineers and ship the importer."),
        ]]))
        let item = try menuItem(#selector(AppDelegate.importDocuments(_:)))
        XCTAssertEqual(item.keyEquivalent, "i")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .shift])
        let document = try runImport(url, expectedName: "Quarterly report.md", type: "PDF", shot: "import-pdf")
        XCTAssertTrue(document.text.contains("# Quarterly report") || document.text.contains("## Quarterly report"), document.text)
        XCTAssertTrue(document.text.contains("Revenue grew in every region this quarter."), document.text)
        XCTAssertTrue(document.text.contains("Next steps"), document.text)
    }

    func testImportDOCX() throws {
        let docx = TestDocxBuilder()
        docx.addHeading("Project brief", level: 1)
        docx.addParagraphWithRuns([.init(text: "The importer keeps "), .init(text: "bold", bold: true),
                                   .init(text: " and "), .init(text: "italic", italic: true), .init(text: " text.")])
        docx.addHeading("Scope", level: 2)
        docx.addParagraph("Word files become Markdown.")
        let url = try fixture("Project brief.docx", docx.build())
        let document = try runImport(url, expectedName: "Project brief.md", type: "DOCX", shot: "import-docx")
        XCTAssertTrue(document.text.contains("# Project brief"), document.text)
        XCTAssertTrue(document.text.contains("**bold**"), document.text)
        XCTAssertTrue(document.text.contains("_italic_"), document.text)
        XCTAssertTrue(document.text.contains("## Scope"), document.text)
    }

    func testImportEPUB() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><h1>Chapter One</h1><p>It was a quiet morning.</p></body></html>")
        epub.addChapter(id: "ch2", href: "ch2.xhtml", html: "<html><body><h1>Chapter Two</h1><p>The ship left at noon.</p></body></html>")
        let url = try fixture("Short story.epub", epub.build())
        let document = try runImport(url, expectedName: "Short story.md", type: "EPUB", shot: "import-epub")
        let text = document.text
        XCTAssertTrue(text.contains("# Chapter One"), text)
        XCTAssertTrue(text.contains("# Chapter Two"), text)
        let one = try XCTUnwrap(text.range(of: "Chapter One")), two = try XCTUnwrap(text.range(of: "Chapter Two"))
        XCTAssertLessThan(one.lowerBound, two.lowerBound, "chapters in spine order")
    }

    /// Opening a PDF (Open With, a Finder double-click, drag to the Dock) imports it too.
    func testOpeningAPDFImportsIt() throws {
        let url = try fixture("Opened.pdf", makeTextPDF(pages: [[(.body, "Opened through the document controller.")]]))
        var opened: NSDocument?
        var failure: Error?
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            opened = document; failure = error
        }
        XCTAssertTrue(spin(until: { opened != nil || failure != nil }, timeout: 30))
        XCTAssertNil(failure)
        let document = try XCTUnwrap(opened as? MarkdownDocument)
        XCTAssertNil(document.fileURL)
        XCTAssertEqual(document.displayName, "Opened.md")
        XCTAssertTrue(document.text.contains("Opened through the document controller."), document.text)
    }

    /// A Word 97–2003 file (.doc) imports inside the sandboxed (Debug) app.
    func testImportDOCInTheSandboxedApp() throws {
        XCTAssertNotNil(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"],
                        "the test host runs sandboxed, as the App Store app does")
        let source = NSAttributedString(string: "Minutes from the Word 97 era.", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let data = try source.data(from: NSRange(location: 0, length: source.length),
                                   documentAttributes: [.documentType: NSAttributedString.DocumentType.docFormat])
        let url = try fixture("Minutes.doc", data)
        let document = try runImport(url, expectedName: "Minutes.md", type: "DOC", shot: nil)
        XCTAssertTrue(document.text.contains("Minutes from the Word 97 era."), document.text)
    }

    /// A password-protected PDF asks for the password in a sheet on its tab, then imports.
    func testLockedPDFAsksForThePasswordThenImports() throws {
        let url = try fixture("Locked.pdf", Self.lockedPDF(password: "password123", text: "Secret content"))
        var result: (MarkdownDocument?, Error?)?
        ImportCoordinator.start(url, display: true) { result = ($0, $1) }
        let document = try XCTUnwrap(newDocuments().first)
        let window = try XCTUnwrap(document.mainController?.window)
        XCTAssertTrue(spin(until: { window.attachedSheet != nil }, timeout: 30), "the password sheet shows")
        let sheet = try XCTUnwrap(window.attachedSheet)
        let field = try XCTUnwrap(views(of: NSSecureTextField.self, in: sheet.contentView).first)
        try snapshotSheet(sheet, "import-locked-pdf-password")
        field.stringValue = "password123"
        let importButton = try XCTUnwrap(views(of: NSButton.self, in: sheet.contentView).first { $0.title == L10n.text("Import") })
        importButton.performClick(nil)
        XCTAssertTrue(spin(until: { result != nil }, timeout: 30))
        XCTAssertNil(result?.1)
        XCTAssertTrue(result?.0 === document)
        XCTAssertTrue(document.text.contains("Secret content"), document.text)
    }

    /// Cancel in the password sheet closes the tab and reports no error.
    func testLockedPDFCancelClosesTheTab() throws {
        let url = try fixture("Locked.pdf", Self.lockedPDF(password: "password123", text: "Secret content"))
        var result: (MarkdownDocument?, Error?)?
        ImportCoordinator.start(url, display: true) { result = ($0, $1) }
        let document = try XCTUnwrap(newDocuments().first)
        let window = try XCTUnwrap(document.mainController?.window)
        XCTAssertTrue(spin(until: { window.attachedSheet != nil }, timeout: 30))
        let sheet = try XCTUnwrap(window.attachedSheet)
        let cancel = try XCTUnwrap(views(of: NSButton.self, in: sheet.contentView).first { $0.title == L10n.text("Cancel") })
        cancel.performClick(nil)
        XCTAssertTrue(spin(until: { result != nil }, timeout: 30))
        XCTAssertNil(result?.0)
        XCTAssertEqual((result?.1 as NSError?)?.code, NSUserCancelledError)
        XCTAssertFalse(NSDocumentController.shared.documents.contains(document), "the tab is closed")
    }

    /// An EPUB with DRM-encrypted chapters is refused with a clear message, and leaves no tab.
    func testDRMEPUBIsRefused() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>Encrypted.</p></body></html>")
        epub.encryptionXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <EncryptedData>
            <EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/>
            <CipherData><CipherReference URI="ch1.xhtml"/></CipherData>
        </EncryptedData>
        </encryption>
        """
        let url = try fixture("Protected.epub", epub.build())
        var result: (MarkdownDocument?, Error?)?
        ImportCoordinator.start(url, display: true) { result = ($0, $1) }
        XCTAssertTrue(spin(until: { result != nil }, timeout: 30))
        XCTAssertNil(result?.0)
        let message = try XCTUnwrap(result?.1?.localizedDescription)
        XCTAssertTrue(message.contains(L10n.text("Hashmark can only import books without copy protection (DRM).")), message)
        XCTAssertTrue(newDocuments().isEmpty, "no tab is left behind")
    }

    /// Closing the tab while an import runs cancels it: no error, and nothing is left open.
    func testClosingTheTabCancelsTheImport() throws {
        let pages = (1...40).map { [(PDFTextStyle.heading, "Page \($0)"), (.body, "Body text on page \($0).")] }
        let url = try fixture("Long.pdf", makeTextPDF(pages: pages))
        var result: (MarkdownDocument?, Error?)?
        ImportCoordinator.start(url, display: true) { result = ($0, $1) }
        let document = try XCTUnwrap(newDocuments().first)
        XCTAssertNotNil(document.mainController?.importProgress, "the import is running")
        document.close() // before the run loop turns, so the import can't have finished first
        XCTAssertTrue(spin(until: { result != nil }, timeout: 30))
        XCTAssertNil(result?.0)
        XCTAssertEqual((result?.1 as NSError?)?.code, NSUserCancelledError)
        XCTAssertFalse(NSDocumentController.shared.documents.contains(document))
    }

    /// A new empty window shows the one-time import tip in its status bar.
    func testEmptyWindowShowsTheImportTip() throws {
        let defaults = UserDefaults.standard
        let keys = ["ImportTipWindows", "ImportTipRetired"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        keys.forEach(defaults.removeObject(forKey:))
        let controller = try openUntitled()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(waitForLabel(L10n.text("Drop a PDF or Word file here to import it as Markdown"), in: window))
        try snapshots(controller, "import-tip")
    }

    // MARK: Services

    /// The Services entries are declared and their handlers convert a selection.
    func testServicesAreDeclaredAndConvert() throws {
        let services = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        let messages = Set(services.compactMap { $0["NSMessage"] as? String })
        XCTAssertTrue(messages.isSuperset(of: ["copyAsRichText", "convertToMarkdown", "newMarkdownNoteFromSelection"]), "\(messages)")

        let selection = NSPasteboard(name: .init(UUID().uuidString))
        defer { selection.releaseGlobally() }
        selection.clearContents()
        selection.setString("Title", forType: .string)
        selection.setString("<h2>Title</h2><p>From <b>Safari</b>.</p>", forType: .html)
        var error: NSString?
        (NSApp.delegate as? AppDelegate)?.newMarkdownNoteFromSelection(selection, userData: nil, error: &error)
        XCTAssertNil(error)
        let document = try XCTUnwrap(waitForNewDocument())
        XCTAssertTrue(document.text.contains("## Title"), document.text)
        XCTAssertTrue(document.text.contains("**Safari**"), document.text)
    }

    // MARK: Fixtures

    static let sample = """
    # Release plan

    Hashmark 1.2 brings **paste**, `Copy As` and import.

    ## Steps

    1. Paste an answer from a chat app
    2. Copy it out as rich text

    | Format | Status |
    | ------ | ------ |
    | PDF    | Done   |
    | DOCX   | Done   |

    > Markdown in, Markdown out.

    ```swift
    let tokens = TokenEstimate(text).approximateTokens
    ```

    """

    static func lockedPDF(password: String, text: String) -> Data {
        var rect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        let info: [CFString: Any] = [kCGPDFContextUserPassword: password as CFString,
                                     kCGPDFContextOwnerPassword: (password + "-owner") as CFString]
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &rect, info as CFDictionary) else { return Data() }
        context.beginPage(mediaBox: &rect)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        context.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(line, context)
        context.endPage()
        context.closePDF()
        return data as Data
    }

    private func fixture(_ name: String, _ data: Data) throws -> URL {
        let url = try makeTempDirectory().appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    // MARK: Helpers

    private func setClipboard(html: String?, plain: String?) {
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        if let html { item.setString(html, forType: .html) }
        if let plain { item.setString(plain, forType: .string) }
        board.writeObjects([item])
    }

    private func openUntitled() throws -> DocumentWindowController {
        let document = try XCTUnwrap(try NSDocumentController.shared.openUntitledDocumentAndDisplay(true) as? MarkdownDocument)
        let controller = try XCTUnwrap(document.mainController)
        controller.window?.setContentSize(Self.windowSize)
        spin(for: 0.3)
        return controller
    }

    private func openFile(_ text: String) throws -> (MarkdownDocument, DocumentWindowController) {
        let url = try makeTempDirectory().appendingPathComponent("Release plan.md")
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        NSDocumentController.shared.addDocument(document)
        document.makeWindowControllers()
        document.showWindows()
        let controller = try XCTUnwrap(document.mainController)
        controller.window?.setContentSize(Self.windowSize)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))
        return (document, controller)
    }

    private static let windowSize = NSSize(width: 1100, height: 680)

    private func runImport(_ url: URL, expectedName: String, type: String, shot: String?) throws -> MarkdownDocument {
        // ImportCoordinator.start is what File ▸ Import (for each chosen file), drag and drop and
        // Open With all call. (Not importFiles: on a failure it shows a modal alert, which would
        // hang an unattended run instead of failing the test.)
        var result: (MarkdownDocument?, Error?)?
        ImportCoordinator.start(url, display: true) { result = ($0, $1) }
        // The tab exists at once, read-only, with the progress in its status bar. The conversion's
        // result arrives through the main queue, so it can't land before these checks.
        let document = try XCTUnwrap(newDocuments().first, "Import opened a tab")
        let controller = try XCTUnwrap(document.mainController)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(document.displayName, expectedName)
        XCTAssertNotNil(controller.importProgress)
        XCTAssertFalse(controller.textView.isEditable, "read-only while importing")
        XCTAssertTrue(labels(in: window.contentView).contains { $0.hasPrefix(L10n.format("Importing %@…", url.lastPathComponent)) },
                      "\(labels(in: window.contentView))")
        if let shot {
            window.setContentSize(Self.windowSize)
            try snapshots(controller, "\(shot)-progress", settle: 0)
        }
        XCTAssertTrue(spin(until: { result != nil }, timeout: 60), "the import finished")
        XCTAssertNil(result?.1)
        XCTAssertTrue(result?.0 === document)
        XCTAssertNil(controller.importProgress)
        XCTAssertTrue(controller.textView.isEditable)
        XCTAssertNil(document.fileURL, "an imported tab is untitled until saved")
        XCTAssertTrue(document.isDocumentEdited)
        XCTAssertEqual(document.displayName, expectedName)
        XCTAssertTrue(waitForLabel(L10n.format("Imported from %@", type), in: window, prefix: true))
        if let shot {
            XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))
            try snapshots(controller, shot)
        }
        return document
    }

    private func newDocuments() -> [MarkdownDocument] {
        NSDocumentController.shared.documents
            .filter { !documentsBefore.contains(ObjectIdentifier($0)) }
            .compactMap { $0 as? MarkdownDocument }
    }

    private func waitForNewDocument() -> MarkdownDocument? {
        spin(until: { !newDocuments().isEmpty }, timeout: 15)
        return newDocuments().first
    }

    /// The main menu's item for `action` (searched through every submenu).
    private func menuItem(_ action: Selector) throws -> NSMenuItem {
        func find(in menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if item.action == action { return item }
                if let sub = item.submenu, let found = find(in: sub) { return found }
            }
            return nil
        }
        let menu = try XCTUnwrap(NSApp.mainMenu)
        menu.update()
        return try XCTUnwrap(find(in: menu), "no menu item for \(action)")
    }

    /// Sends a menu item's action as a click on it would: to the first object in the window's
    /// responder chain that handles it, if that object enables it. (Walked by hand: under the
    /// test runner the app isn't active, so no window is key.)
    private func send(_ item: NSMenuItem, in window: NSWindow) -> Bool {
        guard let action = item.action else { return false }
        var responder: NSResponder? = window.firstResponder
        while let current = responder, !current.responds(to: action) { responder = current.nextResponder }
        guard let target = responder ?? (window.delegate as? NSResponder) else { return false }
        if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { return false }
        return target.tryToPerform(action, with: item)
    }

    private func views<T: NSView>(of type: T.Type, in view: NSView?) -> [T] {
        guard let view else { return [] }
        let own: [T] = (view as? T).map { [$0] } ?? []
        return own + view.subviews.flatMap { views(of: type, in: $0) }
    }

    private func labels(in view: NSView?) -> [String] {
        views(of: NSTextField.self, in: view).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
    }

    private func waitForLabel(_ text: String, in window: NSWindow, prefix: Bool = false) -> Bool {
        let found = spin(until: { labels(in: window.contentView).contains { prefix ? $0.hasPrefix(text) : $0 == text } }, timeout: 10)
        if !found { XCTFail("no label \"\(text)\" in \(labels(in: window.contentView))") }
        return found
    }

    // MARK: Screenshots

    /// The window in the light and the dark appearance.
    /// `settle: 0` takes both without turning the run loop (an import's result arrives through
    /// the main queue, so it can't land in between); the preview, blank then, is left out.
    private func snapshots(_ controller: DocumentWindowController, _ name: String, settle: TimeInterval = 0.8) throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            if settle > 0 { spin(for: settle) }
            try attach(try snapshot(controller, preview: settle > 0), name: "e2e-\(name)-\(suffix).png")
        }
        NSApp.appearance = savedAppearance
        if settle > 0 { spin(for: 0.2) }
    }

    private func snapshotSheet(_ sheet: NSWindow, _ name: String) throws {
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            NSApp.appearance = NSAppearance(named: appearance)
            spin(for: 0.3)
            let frame = try XCTUnwrap(sheet.contentView?.superview ?? sheet.contentView)
            let rep = try XCTUnwrap(frame.bitmapImageRepForCachingDisplay(in: frame.bounds))
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try attach(try XCTUnwrap(rep.representation(using: .png, properties: [:])), name: "e2e-\(name)-\(suffix).png")
        }
        NSApp.appearance = savedAppearance
    }

    private func attach(_ png: Data, name: String) throws {
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-screenshots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appendingPathComponent(name))
    }

    /// The window's views, with the editor's text and the preview's web content drawn in (neither
    /// draws through cacheDisplay on its own when the window is layer-backed).
    private func snapshot(_ controller: DocumentWindowController, preview: Bool = true) throws -> Data {
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        // The window's own background (drawn by its frame view, not the content view), so the
        // status bar and the gaps aren't transparent.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            window.backgroundColor.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let views = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: views)
        let viewsImage = NSImage(size: content.bounds.size)
        viewsImage.addRepresentation(views)
        func draw(_ image: NSImage?, at frame: NSRect) {
            guard let image else { return }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: content.isFlipped ? NSRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame)
            NSGraphicsContext.restoreGraphicsState()
        }
        draw(viewsImage, at: content.bounds)
        let editor = controller.textView
        if let scroll = editor.enclosingScrollView, !scroll.isHiddenOrHasHiddenAncestor, scroll.frame.width > 10,
           let editorRep = editor.bitmapImageRepForCachingDisplay(in: editor.visibleRect) {
            editor.cacheDisplay(in: editor.visibleRect, to: editorRep)
            let image = NSImage(size: editorRep.size)
            image.addRepresentation(editorRep)
            draw(image, at: scroll.contentView.convert(scroll.contentView.bounds, to: content))
        }
        let web = controller.preview.webView
        if preview, !web.isHiddenOrHasHiddenAncestor, web.window != nil, web.frame.width > 10 {
            var image: NSImage?
            var done = false
            web.takeSnapshot(with: nil) { snapshot, _ in image = snapshot; done = true }
            XCTAssertTrue(spin(until: { done }))
            // The snapshot leaves out the part of the web view under the toolbar, so it's shorter
            // than the view: draw it at its own aspect ratio, aligned with the view's bottom.
            var frame = web.convert(web.bounds, to: content)
            print("e2e snapshot: web view \(frame.size), snapshot \(image?.size ?? .zero), content \(content.bounds.size), layout \(window.contentLayoutRect)")
            if let size = image?.size, size.width > 0 {
                let height = size.height * frame.width / size.width
                if !content.isFlipped { frame.size.height = height } else { frame.origin.y = frame.maxY - height; frame.size.height = height }
            }
            draw(image, at: frame)
        }
        // Below the title bar and toolbar only (the frame view draws those, so they'd be blank).
        let full = try XCTUnwrap(rep.cgImage)
        let scale = CGFloat(full.height) / content.bounds.height
        let visible = window.contentLayoutRect.height * scale
        let cropped = try XCTUnwrap(full.cropping(to: CGRect(x: 0, y: CGFloat(full.height) - visible,
                                                             width: CGFloat(full.width), height: visible)))
        return try XCTUnwrap(NSBitmapImageRep(cgImage: cropped).representation(using: .png, properties: [:]))
    }
}
