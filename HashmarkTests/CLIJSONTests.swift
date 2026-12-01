import XCTest
@testable import HashmarkCore

/// `--json` objects: stable keys, and the same document facts the human commands print.
final class CLIJSONTests: XCTestCase {
    private let markdown = """
    ---
    title: Notes
    ---
    # One

    A [word](https://example.com) here.

    ## Two

    """

    func testStatsMatchTheStatusBarRule() {
        let stats = CLIDocument.statistics(of: markdown)
        // title, Notes, One, A, word, here, Two. The URL is not a word, and neither are # or ---.
        XCTAssertEqual(stats.words, 7, "the link target is not a word, and the heading marks are not words")
        XCTAssertEqual(stats.characters, markdown.count)
        XCTAssertEqual(stats.readingMinutes, 1)
        let json = CLIJSON.stats(words: stats.words, characters: stats.characters, readingMinutes: stats.readingMinutes)
        XCTAssertEqual(json["command"] as? String, "stats")
        XCTAssertEqual(json["words_per_minute"] as? Int, 230)
        XCTAssertEqual(json["ok"] as? Bool, true)
    }

    func testEmptyDocumentHasNoReadingTime() {
        let stats = CLIDocument.statistics(of: "")
        XCTAssertEqual(stats.words, 0)
        XCTAssertEqual(stats.readingMinutes, 0)
    }

    func testHeadingsJSON() {
        let headings = CLIDocument.headings(of: markdown, frontMatter: false)
        XCTAssertEqual(headings.map(\.title), ["One", "Two"])
        XCTAssertEqual(headings.map(\.level), [1, 2])
        XCTAssertEqual(headings.map(\.line), [4, 8], headings.map { "\($0.line) \($0.title)" }.joined(separator: ", "))
        let objects = CLIJSON.headings(headings)
        XCTAssertEqual(objects[0]["anchor"] as? String, "one")
        XCTAssertEqual(objects[1]["line"] as? Int, 8)
    }

    func testHTMLIsSanitizedAndFrontMatterIsOptional() {
        let hidden = CLIDocument.htmlFragment(of: markdown, frontMatter: false)
        XCTAssertFalse(hidden.contains("mdr-front-matter"))
        XCTAssertTrue(hidden.contains("<h1"))
        let shown = CLIDocument.htmlFragment(of: markdown, frontMatter: true)
        XCTAssertTrue(shown.contains("mdr-front-matter"))
        let hostile = CLIDocument.htmlFragment(of: "<script>alert(1)</script>\n# Hi\n", frontMatter: false)
        XCTAssertFalse(hostile.contains("<script"))
        XCTAssertTrue(hostile.contains("Hi"))
    }

    func testHTMLPageForbidsScriptsAndNetwork() {
        let page = CLIDocument.htmlPage(of: "# Hi\n", frontMatter: false, title: "Notes")
        XCTAssertTrue(page.contains("script-src &#39;none&#39;"), page)
        XCTAssertTrue(page.contains("connect-src &#39;none&#39;"), page)
        XCTAssertTrue(page.contains("<h1"))
        XCTAssertTrue(page.contains("Notes"))
    }

    func testErrorObject() throws {
        let error = CLIError.unknownOption("--nope")
        let data = CLIJSON.data(CLIJSON.error(error))
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(object?["ok"] as? Bool, false)
        let detail = object?["error"] as? [String: Any]
        XCTAssertEqual(detail?["code"] as? String, "unknown_option")
        XCTAssertEqual(detail?["message"] as? String, "unknown option --nope")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasSuffix("\n"))
    }

    func testJSONBytesAreStable() {
        let first = CLIJSON.string(["ok": true, "command": "cat", "width": NSNull(), "text": "Hi\n"])
        let second = CLIJSON.string(["text": "Hi\n", "ok": true, "width": NSNull(), "command": "cat"])
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.contains("\"command\" : \"cat\""))
    }
}
