import XCTest
@testable import HashmarkCore

final class WebArchiveImporterTests: XCTestCase {

    func testBasicWebArchive() throws {
        let html = "<html><body><h1>Archived Page</h1><p>Content here.</p></body></html>"
        let data = makeWebArchive(html: html, url: "https://example.com/page")
        let result = try WebArchiveImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("# Archived Page"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Content here."), result.markdown)
    }

    func testRelativeLinksResolved() throws {
        let html = "<html><body><p><a href=\"/other\">Link</a></p></body></html>"
        let data = makeWebArchive(html: html, url: "https://example.com/page")
        let result = try WebArchiveImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("https://example.com/other"), result.markdown)
    }

    func testEncodingFromPlist() throws {
        let html = "<html><body><h2>Encoded</h2></body></html>"
        let data = makeWebArchive(html: html, url: "https://example.com", encoding: "utf-8")
        let result = try WebArchiveImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("Encoded"), result.markdown)
    }

    func testCorruptPlist() {
        let result = WebArchiveImporter.convert(Data("not a plist".utf8))
        XCTAssertEqual(result, .failure(.corrupt))
    }

    func testMissingMainResource() {
        let plist: [String: Any] = ["SomeKey": "SomeValue"]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0) else {
            XCTFail("Could not serialize plist")
            return
        }
        let result = WebArchiveImporter.convert(data)
        XCTAssertEqual(result, .failure(.corrupt))
    }

    func testArticleExtraction() throws {
        let html = """
        <html><body>
        <nav>Nav</nav>
        <article><h1>Article Title</h1><p>Article body.</p></article>
        <aside>Sidebar</aside>
        </body></html>
        """
        let data = makeWebArchive(html: html, url: "https://example.com")
        let result = try WebArchiveImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("Article Title"), result.markdown)
    }

    private func makeWebArchive(html: String, url: String, encoding: String? = nil) -> Data {
        var mainResource: [String: Any] = [
            "WebResourceData": Data(html.utf8),
            "WebResourceMIMEType": "text/html",
            "WebResourceURL": url,
        ]
        if let encoding { mainResource["WebResourceTextEncodingName"] = encoding }
        let plist: [String: Any] = ["WebMainResource": mainResource]
        return (try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)) ?? Data()
    }
}
