import AppKit
import PDFKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class DocumentTests: XCTestCase {

    private func openDocument(text: String, in dir: URL, name: String = "doc.md") throws -> MarkdownDocument {
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        return document
    }

    /// Performs `body` as one user event would: inside its own undo group.
    private func asEvent(_ document: MarkdownDocument, _ body: () -> Void) {
        let undo = document.undoManager!
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    func testOpenEditSaveRoundTrip() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "# Title\n\n- [ ] task\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertEqual(controller.textView.string, "# Title\n\n- [ ] task\n")

        controller.textView.setSelectedRange(NSRange(location: controller.textView.string.utf16.count, length: 0))
        asEvent(document) {
            controller.textView.insertText("More text\n", replacementRange: controller.textView.selectedRange())
        }
        XCTAssertTrue(spin(until: { document.isDocumentEdited }, timeout: 3))

        var saved = false
        document.save(to: document.fileURL!, ofType: document.fileType!, for: .saveOperation) { error in
            XCTAssertNil(error)
            saved = true
        }
        XCTAssertTrue(spin(until: { saved }))
        let onDisk = try String(contentsOf: document.fileURL!, encoding: .utf8)
        XCTAssertEqual(onDisk, "# Title\n\n- [ ] task\nMore text\n")
    }

    func testToggleTaskFromPreviewUpdatesSourceAndIsUndoable() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "# Tasks\n\n- [ ] alpha\n- [x] beta\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)

        asEvent(document) { controller.setTask(line: 3, checked: true) }
        XCTAssertEqual(controller.textView.string, "# Tasks\n\n- [x] alpha\n- [x] beta\n")
        XCTAssertEqual(document.text, controller.textView.string)
        XCTAssertTrue(spin(until: { document.isDocumentEdited }, timeout: 3))

        asEvent(document) { controller.setTask(line: 4, checked: false) }
        XCTAssertEqual(controller.textView.string, "# Tasks\n\n- [x] alpha\n- [ ] beta\n")
        XCTAssertEqual(document.undoManager?.undoActionName, "Uncheck Task")

        document.undoManager?.undo()
        XCTAssertEqual(controller.textView.string, "# Tasks\n\n- [x] alpha\n- [x] beta\n")
        document.undoManager?.undo()
        XCTAssertEqual(controller.textView.string, "# Tasks\n\n- [ ] alpha\n- [x] beta\n")

        XCTAssertTrue(spin(until: { !document.isDocumentEdited }, timeout: 3), "Undoing every change returns to the saved state")

        // Not a task line: nothing changes.
        asEvent(document) { controller.setTask(line: 1, checked: true) }
        XCTAssertEqual(controller.textView.string, "# Tasks\n\n- [ ] alpha\n- [x] beta\n")
    }

    func testPreviewClickTogglesSourceEndToEnd() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "Intro\n\n- [ ] click me\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)
        controller.apply(.split)
        var ready = false
        controller.flushRender { ready = true }
        XCTAssertTrue(spin(until: { ready }, timeout: 15))

        var clicked: Any?
        controller.preview.evaluateInBridgeWorld("document.querySelector('input.task-list-item-checkbox').click(); return true;") {
            clicked = try? $0.get()
        }
        XCTAssertTrue(spin(until: { controller.textView.string.contains("[x]") && clicked != nil }), "Source was not updated by the click")
        XCTAssertEqual(controller.textView.string, "Intro\n\n- [x] click me\n")

        // The preview re-renders with the box checked.
        var checked: Bool?
        XCTAssertTrue(spin(until: {
            controller.preview.evaluateInBridgeWorld("return document.querySelector('input.task-list-item-checkbox').checked;") {
                checked = (try? $0.get()) as? Bool
            }
            self.spin(for: 0.05)
            return checked == true
        }))
    }

    func testPreviewReflectsEditsLive() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "# Start\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)
        controller.textView.setSelectedRange(NSRange(location: controller.textView.string.utf16.count, length: 0))
        controller.textView.insertText("\nA **bold** move\n", replacementRange: controller.textView.selectedRange())

        var html = ""
        XCTAssertTrue(spin(until: {
            controller.preview.snapshot { html = ($0?["html"] as? String) ?? "" }
            self.spin(for: 0.05)
            return html.contains("<strong>bold</strong>")
        }), html)
    }

    func testExportPDFProducesPagedOutput() throws {
        let dir = try makeTempDirectory()
        var text = "# Printable Heading\n\n- [x] done item\n- [ ] open item\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n"
        for i in 1...120 { text += "Paragraph number \(i) with some words to fill the page.\n\n" }
        let document = try openDocument(text: text, in: dir)
        let controller = try XCTUnwrap(document.mainController)
        let pdfURL = dir.appendingPathComponent("out.pdf")

        var result: Bool?
        controller.exportPDF(to: pdfURL) { result = $0 }
        XCTAssertTrue(spin(until: { result != nil }, timeout: 30))
        XCTAssertEqual(result, true)

        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertGreaterThan(pdf.pageCount, 1, "Long document should paginate")
        let firstPage = pdf.page(at: 0)?.string ?? ""
        XCTAssertTrue(firstPage.contains("Printable Heading"), firstPage)
        XCTAssertTrue(firstPage.contains("open item"), firstPage)
        let lastPage = pdf.page(at: pdf.pageCount - 1)?.string ?? ""
        XCTAssertTrue(lastPage.contains("Paragraph number 120"), lastPage)
    }

    func testPrintOperationIsConfiguredForTheRenderedPreview() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "# Print me\n", in: dir)
        let operation = try document.printOperation(withSettings: [:])
        XCTAssertTrue(operation.showsPrintPanel)
        XCTAssertEqual(operation.jobTitle, document.displayName)
        XCTAssertNotNil(operation.view)
        XCTAssertGreaterThan(operation.view?.frame.width ?? 0, 0)
    }

    func testExportHTMLIsSanitizedAndScriptFree() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "# Hi\n\n<script>alert(1)</script><img src=x onerror=alert(1)>\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)
        let html = String(decoding: controller.exportHTMLData(), as: UTF8.self)
        XCTAssertTrue(html.contains("script-src &#39;none&#39;"), html)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertFalse(html.contains("onerror"))
        XCTAssertTrue(html.contains("<h1"))
    }

    func testRevertReloadsEditor() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "original\n", in: dir)
        let controller = try XCTUnwrap(document.mainController)
        controller.textView.insertText("changed ", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(controller.textView.string, "changed original\n")
        try document.revert(toContentsOf: document.fileURL!, ofType: document.fileType!)
        XCTAssertEqual(controller.textView.string, "original\n")
    }

    func testFormattingCommands() throws {
        let dir = try makeTempDirectory()
        let document = try openDocument(text: "word\nline two\n", in: dir)
        let tv = try XCTUnwrap(document.mainController).textView

        tv.setSelectedRange(NSRange(location: 0, length: 4))
        tv.formatBold(nil)
        XCTAssertEqual(tv.string, "**word**\nline two\n")
        tv.formatBold(nil) // toggles off
        XCTAssertEqual(tv.string, "word\nline two\n")

        tv.setSelectedRange(NSRange(location: 6, length: 0))
        tv.formatTaskList(nil)
        XCTAssertEqual(tv.string, "word\n- [ ] line two\n")
        tv.toggleTaskAtCaret(nil)
        XCTAssertEqual(tv.string, "word\n- [x] line two\n")

        tv.setSelectedRange(NSRange(location: 0, length: 0))
        let item = NSMenuItem(); item.tag = 2
        tv.formatHeading(item)
        XCTAssertEqual(tv.string, "## word\n- [x] line two\n")

        // Return continues a task list with an unchecked box.
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length - 1, length: 0))
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "## word\n- [x] line two\n- [ ] \n")
        // Return on an empty item ends the list.
        tv.insertNewline(nil)
        XCTAssertEqual(tv.string, "## word\n- [x] line two\n\n\n")
    }
}
