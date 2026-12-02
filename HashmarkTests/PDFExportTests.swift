import AppKit
import PDFKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Export as PDF and printing of large documents, which are printed in parts (PDFExporter).
/// The 10 MB timing bar (under 30 s, with margin, progress shown, no temp files left) is
/// checked in Release by scripts/measure-export.sh. Debug is too slow to hold that bar.
final class PDFExportTests: XCTestCase {

    func testChunkerJoinsBackToTheOriginalAndCutsBeforeHeadings() {
        var html = "<h1>Title</h1>\n"
        for i in 1...400 {
            html += "<h2 id=\"s\(i)\">Section \(i)</h2>\n<p>Text \(i) with <a href=\"https://example.com/\(i)\">a link</a> &amp; <em>more</em>.</p>\n"
            html += "<pre><code>if a &lt; b { print(\"&gt;\") }</code></pre>\n<ul><li>one<ul><li>two</li></ul></li></ul>\n"
            html += "<table><tr><td>a\(i)</td></tr></table><hr><img src=\"x.png\" alt=\"\">\n"
        }
        let parts = HTMLChunker.parts(of: html, targetBytes: 4_000)
        XCTAssertGreaterThan(parts.count, 10)
        XCTAssertEqual(parts.joined(), html, "parts must join back to exactly the original")
        for part in parts.dropFirst() {
            XCTAssertTrue(part.hasPrefix("<h2"), "a part starts at a section heading: \(part.prefix(40))")
        }
    }

    func testChunkerSkipsMarkupInsideRawTextCommentsAndAttributes() {
        // A diagram's <style> with selectors like "a > b", a comment holding tags, quoted ">" in
        // attributes and self-closing SVG elements must not end (or open) a block early.
        let block = """
        <div class="mdr-diagram"><svg viewBox="0 0 10 10"><style>.a > .b { fill: red } </div></style>\
        <path d="M0 0" /><g title="x > y"><rect width="1"/></g></svg></div>
        <!-- <div> not a block </div> -->
        <p data-note='</p>'>Paragraph</p>

        """
        let html = String(repeating: block, count: 200)
        let starts = HTMLChunker.topLevelBlockStarts(Array(html.utf8))
        XCTAssertEqual(starts.count, 600, "three top-level nodes per block (div, comment, p)")
        let parts = HTMLChunker.parts(of: html, targetBytes: 2_000)
        XCTAssertEqual(parts.joined(), html)
        for part in parts { XCTAssertTrue(part.hasPrefix("<div class=\"mdr-diagram\">") || part.hasPrefix("<!--") || part.hasPrefix("<p")) }
    }

    func testSmallDocumentIsOnePart() {
        XCTAssertEqual(HTMLChunker.parts(of: "<p>Hello</p>", targetBytes: 1_000), ["<p>Hello</p>"])
    }

    /// Half the cores left a 10 MB export on four web views, which is the 30 s bar with no margin.
    func testALargeExportUsesMoreThanHalfTheCores() {
        XCTAssertEqual(PDFExporter.workerCount(parts: 106, cores: 8), 6)
        XCTAssertEqual(PDFExporter.workerCount(parts: 106, cores: 4), 2)
        XCTAssertEqual(PDFExporter.workerCount(parts: 1, cores: 8), 1)
    }

    /// A document exported in parts: every part's pages, in order, with their web links, and
    /// progress shown in the window while it runs.
    func testExportInPartsKeepsEveryPageInOrderWithLinksAndShowsProgress() throws {
        var text = "# Exported\n\nFIRSTWORD starts the document.\n\n"
        for i in 1...600 {
            text += "## Section \(i)\n\nParagraph \(i) with a [link](https://example.com/\(i)) and `code`.\n\n"
            text += "```swift\nlet value\(i) = \(i)\n```\n\n"
        }
        text += "LASTWORD ends it.\n"
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("Big.md")
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock { document.close() }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 30))

        let previous = PDFExporter.partBytes
        PDFExporter.partBytes = 20_000 // several parts for a test-sized document
        defer { PDFExporter.partBytes = previous }
        let pdfURL = dir.appendingPathComponent("Big.pdf")
        var result: Bool?
        var progressSeen = false, fractions: [Double] = []
        controller.exportPDF(to: pdfURL) { result = $0 }
        let finished = spin(until: {
            if let strip = self.findView(in: controller.window?.contentView, id: "exportProgress"),
               let bar = self.findView(in: strip, where: { $0 is NSProgressIndicator }) as? NSProgressIndicator {
                progressSeen = true
                fractions.append(bar.doubleValue)
            }
            return result != nil
        }, timeout: 120)
        XCTAssertTrue(finished, "export did not finish")
        XCTAssertEqual(result, true)
        XCTAssertTrue(progressSeen, "no progress shown while exporting")
        XCTAssertGreaterThan(fractions.max() ?? 0, fractions.min() ?? 0, "progress never moved")
        XCTAssertNil(findView(in: controller.window?.contentView, id: "exportProgress"), "progress left on screen")

        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL))
        XCTAssertGreaterThan(pdf.pageCount, 10)
        XCTAssertTrue(pdf.page(at: 0)?.string?.contains("FIRSTWORD") ?? false)
        XCTAssertTrue(pdf.page(at: pdf.pageCount - 1)?.string?.contains("LASTWORD") ?? false)
        // Sections appear in order across parts, and links still work.
        var lastSection = 0, links = 0
        for i in 0..<pdf.pageCount {
            guard let page = pdf.page(at: i) else { continue }
            links += page.annotations.filter { $0.url?.host == "example.com" }.count
            for match in (page.string ?? "").matches(of: /Section (\d+)/) {
                let n = Int(match.1)!
                XCTAssertGreaterThan(n, lastSection, "Section \(n) after \(lastSection) on page \(i + 1)")
                lastSection = n
            }
        }
        XCTAssertEqual(lastSection, 600)
        // The joined file is well formed: every cross-reference entry points at its object.
        let bytes = try Data(contentsOf: pdfURL)
        let pdfText = String(decoding: bytes, as: UTF8.self)
        let tail = String(decoding: bytes.suffix(64), as: UTF8.self)
        let xref = try XCTUnwrap(Int(tail.components(separatedBy: "startxref")[1].split(separator: "\n")[0]))
        let lines = String(decoding: bytes[xref...], as: UTF8.self).split(separator: "\n")
        let count = try XCTUnwrap(Int(lines[1].split(separator: " ")[1]))
        for k in 1..<count where lines[2 + k].hasSuffix("n ") || lines[2 + k].contains(" n") {
            let offset = try XCTUnwrap(Int(lines[2 + k].prefix(10)))
            XCTAssertTrue(bytes[offset...].starts(with: Data("\(k) 0 obj".utf8)), "object \(k)")
        }
        XCTAssertEqual(pdfText.components(separatedBy: "%PDF-").count, 2, "one header: parts' headers aren't copied")
        XCTAssertGreaterThanOrEqual(links, 600, "web links lost when joining parts")
    }

    private func findView(in view: NSView?, id: String) -> NSView? {
        findView(in: view) { $0.accessibilityIdentifier() == id }
    }

    private func findView(in view: NSView?, where match: (NSView) -> Bool) -> NSView? {
        guard let view else { return nil }
        if match(view) { return view }
        for sub in view.subviews { if let found = findView(in: sub, where: match) { return found } }
        return nil
    }
}
