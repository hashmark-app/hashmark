import AppKit
import HashmarkCore
import XCTest
@testable import Hashmark

final class DocumentControllerImportTests: XCTestCase {
    func testImportedName() {
        XCTAssertEqual(ImportCoordinator.name(for: "Quarterly report.pdf"), "Quarterly report.md")
        XCTAssertEqual(ImportCoordinator.name(for: "...Q1/Q2:final.v2.docx"), "Q1-Q2-final.v2.md")
        XCTAssertEqual(ImportCoordinator.name(for: "....pdf"), L10n.text("Untitled") + ".md")
    }

    /// The Pages message must not create a document: with no window to host the note it's an alert.
    func testPagesNoticeWithoutAWindowIsAnAlertAndCreatesNoDocument() {
        let before = NSDocumentController.shared.documents.count
        guard case .alert = ImportCoordinator.pagesNoticeTarget(host: nil) else { return XCTFail("expected an alert") }
        XCTAssertEqual(NSDocumentController.shared.documents.count, before)
    }

    func testRouting() {
        func url(_ name: String) -> URL { URL(fileURLWithPath: "/fixtures").appendingPathComponent(name) }
        for name in ["a.pdf", "a.DOCX", "a.doc", "a.epub", "a.rtf", "a.rtfd", "a.htm", "a.webarchive"] {
            XCTAssertEqual(ImportRoute.open(url(name)), .convert)
            XCTAssertEqual(ImportRoute.drop(url(name), empty: false, option: false), .convert)
        }
        for name in ["a.md", "a.txt", "README"] { XCTAssertEqual(ImportRoute.open(url(name)), .existing) }
        XCTAssertEqual(ImportRoute.open(url("a.pages")), .pages)
        let image = url("scan.png")
        XCTAssertEqual(ImportRoute.open(image), .convert)
        XCTAssertEqual(ImportRoute.drop(image, empty: false, option: false), .existing)
        XCTAssertEqual(ImportRoute.drop(image, empty: true, option: false), .convert)
        XCTAssertEqual(ImportRoute.drop(image, empty: false, option: true), .convert)
        XCTAssertEqual(ImportRoute.open(FileManager.default.temporaryDirectory), .folder)
    }

    func testOpeningPDFProducesAnEditedUntitledDocument() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        let view = NSTextField(labelWithString: "Quarterly report with a complete line of readable text.")
        view.sizeToFit()
        try view.dataWithPDF(inside: view.bounds).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let finished = expectation(description: "Imported")
        NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { document, _, error in
            defer { finished.fulfill() }
            XCTAssertNil(error)
            guard let doc = document as? MarkdownDocument else { return XCTFail("Missing imported tab") }
            defer { doc.close() }
            XCTAssertNil(doc.fileURL)
            XCTAssertTrue(doc.isDocumentEdited)
            XCTAssertTrue(doc.text.contains("Quarterly report"))
            let expected = url.deletingPathExtension().lastPathComponent + ".md"
            XCTAssertEqual(doc.displayName, expected)
            let panel = NSSavePanel()
            XCTAssertTrue(doc.prepareSavePanel(panel))
            XCTAssertEqual(panel.nameFieldStringValue, expected)
            XCTAssertEqual(doc.mainController?.textView.selectedRange().location, 0)
        }
        waitForExpectations(timeout: 10)
    }

    func testImportTipRetiresAfterThreeWindowsOrFirstSuccess() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for _ in 0..<3 { XCTAssertTrue(ImportTip.claim(defaults)) }
        XCTAssertFalse(ImportTip.claim(defaults))
        defaults.removePersistentDomain(forName: suite)
        ImportTip.retire(defaults)
        XCTAssertFalse(ImportTip.claim(defaults))
        XCTAssertFalse(TerminalTip.isDismissed(in: defaults))
    }
}
