import AppKit
import XCTest
@testable import HashmarkCore

final class ImporterTests: XCTestCase {
    private func fixture(_ ext: String, _ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testPagesAndUnsupported() {
        let pages = Importer.importFile(at: URL(fileURLWithPath: "/sample.PAGES"))
        XCTAssertEqual(pages, .failure(.pagesUnsupported))
        if case .failure(let failure) = pages {
            XCTAssertEqual(failure.recoverySuggestion, "Export from Pages as Word (File ▸ Export To ▸ Word), then import.")
        }
        XCTAssertEqual(Importer.importFile(at: URL(fileURLWithPath: "/sample.xlsx")), .failure(.unsupported))
        XCTAssertEqual(Importer.importFile(at: URL(string: "https://example.invalid/page.html")!), .failure(.unsupported))
    }

    func testEmptyCorruptAndMissing() throws {
        XCTAssertEqual(Importer.importFile(at: try fixture("docx", Data())), .failure(.empty))
        for ext in ["epub", "pdf", "webarchive", "png"] {
            XCTAssertEqual(Importer.importFile(at: try fixture(ext, Data("Unreadable".utf8))), .failure(.corrupt), ext)
        }
        XCTAssertEqual(Importer.importFile(at: URL(fileURLWithPath: "/missing.pdf")), .failure(.corrupt))
    }

    func testHTMLAndArchiveSelectMainContent() throws {
        let body = "<nav>Menu</nav><!-- <main>decoy</main> --><article><h1>İstanbul</h1></article><aside>More</aside>"
        XCTAssertEqual(try Importer.importFile(at: fixture("HTML", Data(body.utf8))).get().markdown, "# İstanbul")
        let archive = makeWebArchive(html: "<nav>Menu</nav><main><a href='next'>Next</a></main>",
                                     url: "https://example.org/stories/one")
        XCTAssertEqual(try Importer.importFile(at: fixture("webarchive", archive)).get().markdown,
                       "[Next](https://example.org/stories/next)")
    }

    func testWordAndRichText() throws {
        let text = NSAttributedString(string: "Imported paragraph")
        let range = NSRange(location: 0, length: text.length)
        for (ext, type) in [("doc", NSAttributedString.DocumentType.docFormat), ("rtf", .rtf)] {
            let data = try text.data(from: range, documentAttributes: [.documentType: type])
            XCTAssertEqual(try Importer.importFile(at: fixture(ext, data)).get().markdown, text.string)
        }
        let wrapper = try XCTUnwrap(text.rtfdFileWrapper(from: range, documentAttributes: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".rtfd")
        try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try Importer.importFile(at: url).get().markdown, text.string)
        let serialized = try XCTUnwrap(wrapper.serializedRepresentation)
        XCTAssertEqual(try Importer.importFile(at: fixture("rtfd", serialized)).get().markdown, text.string)
    }

    func testDocxAndZipLimits() throws {
        let docx = TestDocxBuilder()
        docx.addHeading("Report", level: 1)
        docx.addImageParagraph()
        XCTAssertEqual(try Importer.importFile(at: fixture("docx", docx.build())).get(),
                       ImportResult(markdown: "# Report", notes: [.skippedImages(1)]))
        let zip = ZipBuilder()
        zip.addBomb(path: "word/document.xml", uncompressedSize: 20_000, compressedSize: 1)
        XCTAssertEqual(Importer.importFile(at: try fixture("docx", zip.build())), .failure(.zipBomb))
    }

    func testEpubProgressAndCancellation() throws {
        let epub = EpubBuilder()
        for n in 1...2 {
            epub.addChapter(id: "ch\(n)", href: "ch\(n).xhtml", html: "<h1>Chapter \(n)</h1>")
        }
        let url = try fixture("epub", epub.build())
        var chapters: [Int] = []
        let result = try Importer.importFile(at: url, progress: { chapter, total in
            chapters.append(chapter)
            XCTAssertEqual(total, 2)
        }).get()
        XCTAssertEqual(chapters, [1, 2])
        XCTAssertEqual(result.markdown, "# Chapter 1\n\n---\n\n# Chapter 2")
        var cancelled = false
        XCTAssertEqual(Importer.importFile(at: url, progress: { chapter, _ in cancelled = chapter == 2 },
                                           cancel: { cancelled }), .failure(.cancelled))
        epub.hasLCPL = true
        XCTAssertEqual(Importer.importFile(at: try fixture("epub", epub.build())), .failure(.drm))
    }

    func testEpubKeepsChaptersUpToTheLimit() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "start", href: "start.xhtml", html: "<p>Start</p>")
        for n in 1...EpubImporter.maxSpineItems {
            epub.addSpineRef(id: "ch\(n)", href: "missing.xhtml")
        }
        let result = try Importer.importFile(at: fixture("epub", epub.build())).get()
        XCTAssertEqual(result.markdown, "Start")
        XCTAssertTrue(result.notes.contains(.truncatedAtChapter(500)))
        XCTAssertTrue(result.notes.contains(.skippedChapters(499)))
    }

    func testPDFKeepsShortPageInReadingOrder() throws {
        let pages: [[(PDFTextStyle, String)]] = [[(.body, "The first page of the report.")],
                                                 [(.body, "Appendix")],
                                                 [(.body, "The final page of the report.")]]
        let result = try Importer.importFile(at: fixture("pdf", makeTextPDF(pages: pages))).get()
        XCTAssertEqual(result.markdown, "The first page of the report.\n\nAppendix\n\nThe final page of the report.")
    }

    func testPDFProgressAndCancellation() throws {
        let url = try fixture("pdf", makeTextPDF(pages: [[(.body, "First page with enough text.")],
                                                         [(.body, "Final page with enough text.")]]))
        var pages: [Int] = []
        let result = try Importer.importFile(at: url, progress: { page, total in
            pages.append(page)
            XCTAssertEqual(total, 2)
        }).get()
        XCTAssertEqual(pages, [1, 2])
        XCTAssertEqual(result.markdown, "First page with enough text.\n\nFinal page with enough text.")
        var cancelled = false
        XCTAssertEqual(Importer.importFile(at: url, progress: { page, _ in cancelled = page == 2 },
                                           cancel: { cancelled }), .failure(.cancelled))
    }

    func testImageUsesOCR() throws {
        try skipUnlessVisionCanRecognizeText()
        let bitmap = NSBitmapImageRep(cgImage: renderText("Hello World"))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let result = try Importer.importFile(at: fixture("png", data)).get()
        XCTAssertTrue(result.markdown.lowercased().contains("hello"))
    }

    func testSizeLimitAndCancellationBeforeRead() throws {
        let url = try fixture("html", Data())
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(HTMLToMarkdown.maxImportBytes + 1))
        try handle.close()
        XCTAssertEqual(Importer.importFile(at: url), .failure(.tooLarge))
        XCTAssertEqual(Importer.importFile(at: url, cancel: { true }), .failure(.cancelled))
    }
}
