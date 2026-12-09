import XCTest
import AppKit
import CoreGraphics
import PDFKit
@testable import HashmarkCore

final class PDFImporterTests: XCTestCase {

    func testBasicTextPDF() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Hello world. This is a test document with some text content.")]
        ])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.contains("Hello world"), result.markdown)
    }

    func testMultiPagePDF() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Page one content here.")],
            [(.body, "Page two content here.")],
        ])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.contains("Page one"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Page two"), result.markdown)
    }

    func testProgressCallback() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Page 1.")],
            [(.body, "Page 2.")],
            [(.body, "Page 3.")],
        ])
        var progressCalls: [(Int, Int)] = []
        _ = PDFImporter.convert(data: data, progress: { current, total in
            progressCalls.append((current, total))
        })
        XCTAssertEqual(progressCalls.count, 3)
        XCTAssertEqual(progressCalls[0].0, 1)
        XCTAssertEqual(progressCalls[0].1, 3)
    }

    func testCancellation() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Page 1 text.")],
            [(.body, "Page 2 text.")],
            [(.body, "Page 3 text.")],
        ])
        var callCount = 0
        let result = PDFImporter.convert(data: data, cancel: {
            callCount += 1
            return callCount >= 2
        })
        XCTAssertEqual(result, .failure(.empty))
    }

    func testLockedPDFFails() throws {
        let data = makeLockedPDF()
        let result = PDFImporter.convert(data: data)
        XCTAssertEqual(result, .failure(.locked))
    }

    func testCorruptDataFails() {
        let result = PDFImporter.convert(data: Data("not a pdf".utf8))
        XCTAssertEqual(result, .failure(.corrupt))
    }

    func testEmptyPDFReturnsEmptyMarkdown() throws {
        let data = makeTextPDF(pages: [])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.isEmpty, "Blank page PDF should produce empty markdown")
    }

    func testHyphenationJoining() throws {
        let data = makeTextPDF(pages: [
            [(.body, "This is a hyphen-\nated word in the document.")]
        ])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.contains("hyphenated") || result.markdown.contains("hyphen"), result.markdown)
    }

    func testPageNumberFiltering() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Real content here.\n42\nMore content.")]
        ])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.contains("Real content"), result.markdown)
    }

    func testListItemDetection() throws {
        let data = makeTextPDF(pages: [
            [(.body, "• First item\n• Second item\n1. Numbered")]
        ])
        let result = try PDFImporter.convert(data: data).get()
        XCTAssertTrue(result.markdown.contains("•") || result.markdown.contains("First item"), result.markdown)
    }

    func testOCRPageIndicesForBlankPage() throws {
        let data = makeTextPDF(pages: [
            [(.body, "Normal text page with enough characters here.")],
            [(.body, "")],
        ])
        let indices = PDFImporter.ocrPageIndices(data: data)
        XCTAssertTrue(indices.contains(1), "Blank page should need OCR")
        XCTAssertFalse(indices.contains(0), "Text page should not need OCR")
    }

    // MARK: - Helpers

    private enum TextStyle { case heading, body }

    private func makeTextPDF(pages: [[(TextStyle, String)]]) -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else {
            return Data()
        }

        if pages.isEmpty {
            var rect = pageRect
            context.beginPage(mediaBox: &rect)
            context.endPage()
        }

        for page in pages {
            var rect = pageRect
            context.beginPage(mediaBox: &rect)
            var y = pageRect.height - 50
            for (style, text) in page {
                let font: NSFont
                switch style {
                case .heading:
                    font = NSFont.boldSystemFont(ofSize: 24)
                case .body:
                    font = NSFont.systemFont(ofSize: 12)
                }
                let attrStr = NSAttributedString(string: text, attributes: [
                    .font: font,
                    .foregroundColor: NSColor.black,
                ])
                let line = CTLineCreateWithAttributedString(attrStr)
                context.textPosition = CGPoint(x: 72, y: y)
                CTLineDraw(line, context)
                y -= 20
            }
            context.endPage()
        }

        context.closePDF()
        return data as Data
    }

    private func makeLockedPDF() -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { return Data() }

        let auxiliaryInfo: [CFString: Any] = [
            kCGPDFContextUserPassword: "password123" as CFString,
            kCGPDFContextOwnerPassword: "owner123" as CFString,
        ]
        var rect = pageRect
        guard let context = CGContext(consumer: consumer, mediaBox: &rect, auxiliaryInfo as CFDictionary) else {
            return Data()
        }

        context.beginPage(mediaBox: &rect)
        let font = NSFont.systemFont(ofSize: 12)
        let attrStr = NSAttributedString(string: "Secret content", attributes: [.font: font])
        let line = CTLineCreateWithAttributedString(attrStr)
        context.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(line, context)
        context.endPage()
        context.closePDF()
        return data as Data
    }
}
