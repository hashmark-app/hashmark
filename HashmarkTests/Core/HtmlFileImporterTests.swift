import XCTest
@testable import HashmarkCore

final class HtmlFileImporterTests: XCTestCase {

    func testBasicHTMLFile() throws {
        let html = "<html><body><h1>Title</h1><p>Some text.</p></body></html>"
        let result = try HtmlFileImporter.convert(Data(html.utf8)).get()
        XCTAssertTrue(result.markdown.contains("# Title"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Some text."), result.markdown)
    }

    func testHTMLWithArticle() throws {
        let html = """
        <html><body>
        <nav>Navigation stuff</nav>
        <article><h2>Main Content</h2><p>Body text.</p></article>
        <footer>Footer stuff</footer>
        </body></html>
        """
        let result = try HtmlFileImporter.convert(Data(html.utf8)).get()
        XCTAssertTrue(result.markdown.contains("Main Content"), result.markdown)
    }

    func testHTMLWithImages() throws {
        let html = "<html><body><p>Text</p><img src=\"a.png\"><img src=\"b.png\"></body></html>"
        let result = try HtmlFileImporter.convert(Data(html.utf8)).get()
        XCTAssertEqual(result.notes, [.skippedImages(2)])
    }

    func testCharsetDetection() {
        let html = "<html><head><meta charset=\"utf-8\"></head><body><p>Hello</p></body></html>"
        let decoded = HtmlFileImporter.decodeHTML(Data(html.utf8))
        XCTAssertNotNil(decoded)
        XCTAssertTrue(decoded!.contains("Hello"))
    }

    func testLatin1Encoding() throws {
        let html = "<html><head><meta charset=\"iso-8859-1\"></head><body><p>Caf\u{00E9}</p></body></html>"
        guard let data = html.data(using: .isoLatin1) else {
            XCTFail("Could not encode as Latin1")
            return
        }
        let decoded = HtmlFileImporter.decodeHTML(data)
        XCTAssertNotNil(decoded)
    }

    func testEmptyHTMLFails() {
        let result = HtmlFileImporter.convert(Data())
        if case .failure(let error) = result {
            XCTAssertEqual(error, .corrupt)
        } else {
            XCTFail("Expected failure")
        }
    }

    func testMainContentExtraction() {
        let html = "<html><body><header>Nav</header><main><h1>Title</h1><p>Content</p></main><footer>Foot</footer></body></html>"
        let stripped = HtmlFileImporter.stripHTMLMainContent(html)
        XCTAssertTrue(stripped.contains("<main"))
        XCTAssertTrue(stripped.contains("Title"))
        XCTAssertFalse(stripped.contains("<header"))
    }
}
