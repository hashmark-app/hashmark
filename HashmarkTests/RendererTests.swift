import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class RendererTests: XCTestCase {

    func testHeadingsGetAnchors() {
        let html = MarkdownRenderer.render("# Hello World\n\n## Hello World\n\n### What's new?").html
        XCTAssertTrue(html.contains(#"<h1 data-line="1" id="hello-world">Hello World</h1>"#), html)
        XCTAssertTrue(html.contains(#"id="hello-world-1""#), html)
        XCTAssertTrue(html.contains(#"id="whats-new""#), html)
    }

    func testEmphasisStrikethroughAndCode() {
        let html = MarkdownRenderer.render("*a* **b** ~~c~~ `d <e>`").html
        XCTAssertTrue(html.contains("<em>a</em>"))
        XCTAssertTrue(html.contains("<strong>b</strong>"))
        XCTAssertTrue(html.contains("<del>c</del>"))
        XCTAssertTrue(html.contains("<code>d &lt;e&gt;</code>"), html)
    }

    func testTables() {
        let md = """
        | a | b |
        |:--|--:|
        | 1 | 2 |
        """
        let html = MarkdownRenderer.render(md).html
        XCTAssertTrue(html.contains("<table"), html)
        XCTAssertTrue(html.contains(#"<th align="left">a</th>"#), html)
        XCTAssertTrue(html.contains(#"<td align="right">2</td>"#), html)
    }

    func testAutolinksGetSafeRel() {
        let html = MarkdownRenderer.render("see https://example.com now").html
        XCTAssertTrue(html.contains(#"<a href="https://example.com" rel="noopener noreferrer nofollow">https://example.com</a>"#), html)
    }

    func testFencedCodeKeepsLanguageClass() {
        let html = MarkdownRenderer.render("```swift\nlet x = 1 < 2\n```").html
        XCTAssertTrue(html.contains(#"<code class="language-swift hljs"><span class="hljs-keyword">let</span> x"#), html)
        XCTAssertTrue(html.contains("&lt;"), html)
    }

    func testTaskListsAreInteractiveAndMapped() {
        let md = """
        Intro

        - [ ] one
        - [x] two
          - [ ] nested
        - plain
        """
        let result = MarkdownRenderer.render(md)
        XCTAssertEqual(result.taskLines, [3, 4, 5])
        let html = result.html
        XCTAssertTrue(html.contains(#"class="contains-task-list""#), html)
        XCTAssertTrue(html.contains(#"<input type="checkbox" class="task-list-item-checkbox" data-task-line="3">"#), html)
        XCTAssertTrue(html.contains(#"<input type="checkbox" class="task-list-item-checkbox" data-task-line="4" checked>"#), html)
        XCTAssertTrue(html.contains(#"data-task-line="5""#), html)
        XCTAssertFalse(html.contains("disabled"), "Real task checkboxes must be clickable: \(html)")
        // A plain item is not a task item.
        XCTAssertEqual(html.components(separatedBy: "task-list-item-checkbox").count - 1, 3)
    }

    func testOrderedTaskList() {
        let result = MarkdownRenderer.render("1. [ ] first\n2. [X] done")
        XCTAssertEqual(result.taskLines, [1, 2])
        XCTAssertTrue(result.html.contains(#"data-task-line="2" checked"#), result.html)
    }

    func testBlockquotedTaskSyntaxStaysText() {
        // cmark-gfm does not recognise task items inside block quotes; they must
        // render as plain text and never become (mis-mapped) checkboxes.
        let result = MarkdownRenderer.render("> - [ ] quoted")
        XCTAssertTrue(result.taskLines.isEmpty)
        XCTAssertFalse(result.html.contains("<input"), result.html)
    }

    func testRawHTMLCheckboxIsNotATask() {
        let md = "- <input type=\"checkbox\" data-task-line=\"1\"> fake\n"
        let result = MarkdownRenderer.render(md)
        XCTAssertTrue(result.taskLines.isEmpty)
        XCTAssertTrue(result.html.contains(#"<input type="checkbox" disabled>"#), result.html)
        XCTAssertFalse(result.html.contains("data-task-line"), result.html)
    }

    func testFootnotes() {
        let html = MarkdownRenderer.render("Text[^1]\n\n[^1]: Note").html
        XCTAssertTrue(html.contains(#"class="footnotes""#), html)
        XCTAssertTrue(html.contains("Note"), html)
        XCTAssertTrue(html.contains(##"href="#fn-1""##), html)
    }

    func testSafeHTMLIsKept() {
        let html = MarkdownRenderer.render("<details open><summary>More</summary>\n\nHidden <kbd>⌘</kbd> H<sub>2</sub>O</details>").html
        XCTAssertTrue(html.contains("<details open"), html)
        XCTAssertTrue(html.contains("<summary>More</summary>"), html)
        XCTAssertTrue(html.contains("<kbd>⌘</kbd>"), html)
        XCTAssertTrue(html.contains("<sub>2</sub>"), html)
    }

    func testSourceLinesForScrollSync() {
        let html = MarkdownRenderer.render("para one\n\npara two\n\n# head").html
        XCTAssertTrue(html.contains(#"<p data-line="1">"#), html)
        XCTAssertTrue(html.contains(#"<p data-line="3">"#), html)
        XCTAssertTrue(html.contains(#"<h1 data-line="5""#), html)
    }

    func testEmptyAndHugeInputs() {
        XCTAssertEqual(MarkdownRenderer.render("").html, "")
        let big = String(repeating: "- [ ] item **bold** `code`\n", count: 5000)
        let result = MarkdownRenderer.render(big)
        XCTAssertEqual(result.taskLines.count, 5000)
    }

    func testDeeplyNestedInputDoesNotCrash() {
        let nested = String(repeating: "<div>", count: 20_000) + "x" + String(repeating: "</div>", count: 20_000)
        _ = MarkdownRenderer.render(nested)
        let quotes = String(repeating: ">", count: 5000) + " deep"
        _ = MarkdownRenderer.render(quotes)
        let lists = (0..<500).map { String(repeating: "  ", count: $0) + "- x" }.joined(separator: "\n")
        _ = MarkdownRenderer.render(lists)
        // Much deeper hostile nesting through the app's render path (large-stack thread).
        let deeper = String(repeating: "<span><div><b>", count: 100_000) + "x"
        let start = Date()
        XCTAssertTrue(MarkdownRenderer.renderSafely(deeper).html.contains("x"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 10, "Hostile nesting must not stall rendering")
        // Even on a 512 KB GCD worker thread the sanitizer must not overflow.
        let done = expectation(description: "gcd render")
        DispatchQueue.global().async {
            _ = MarkdownRenderer.render(nested)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
    }

    func testNestingLimiter() {
        XCTAssertEqual(HTMLSanitizer.limitNesting("<a><b>x</b></a>", maxDepth: 1), "<a>x</a>")
        XCTAssertEqual(HTMLSanitizer.limitNesting("<p>a<br>b<img src=x></p>", maxDepth: 1), "<p>a<br>b<img src=x></p>")
        XCTAssertEqual(HTMLSanitizer.limitNesting("a < b and 1<2", maxDepth: 1), "a < b and 1<2")
        let ok = "<div><p>fine</p></div>"
        XCTAssertEqual(HTMLSanitizer.limitNesting(ok), ok)
    }

    func testDecodeEncodings() throws {
        XCTAssertEqual(try MarkdownDocument.decode(Data("\u{FEFF}# hi".utf8)), "# hi")
        let latin1 = "caf\u{E9}".data(using: .isoLatin1)!
        XCTAssertEqual(try MarkdownDocument.decode(latin1), "café")
        let utf16 = "# héllo".data(using: .utf16)!
        XCTAssertEqual(try MarkdownDocument.decode(utf16), "# héllo")
    }
}
