import XCTest
@testable import HashmarkCore

final class MarkdownSnifferTests: XCTestCase {

    // MARK: - True: fence alone is enough

    func testFencedCodeBlock() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("```swift\nlet x = 1\n```"))
    }

    func testTildeFence() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("~~~\ncode\n~~~"))
    }

    // MARK: - True: table delimiter alone is enough

    func testTableDelimiterRow() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("| A | B |\n| --- | --- |\n| 1 | 2 |"))
    }

    func testTableWithAlignment() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("| Left | Right |\n| :--- | ---: |\n| a | b |"))
    }

    // MARK: - True: two or more different signals

    func testHeadingAndBold() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("## Plan\n\nThis is **important**."))
    }

    func testHeadingAndInlineCode() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("# Title\nUse `foo()` here."))
    }

    func testListRunAndLink() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("- one\n- two\n\nSee [docs](https://example.com)"))
    }

    func testBlockQuoteAndBold() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("> Note: this is **key**."))
    }

    func testOrderedListRun() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("1. First step\n2. Second step\n\nThat's **it**."))
    }

    func testHeadingAndBlockQuote() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("## Summary\n\n> Important context here"))
    }

    // MARK: - False: a single signal alone

    func testLoneBoldIsNotMarkdown() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("This has a **bold** word in a sentence."))
    }

    func testSingleHeadingOnly() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("# Just a heading"))
    }

    func testSingleInlineCodeOnly() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("Run `npm install` to set up."))
    }

    func testSingleListItemIsNotARun() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("- just one item"))
    }

    // MARK: - False: stray characters

    func testProseWithStrayHash() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("C# is a programming language."))
    }

    func testProseWithHyphen() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("Well - this is just text with a dash."))
    }

    // MARK: - Edge cases

    func testEmptyInput() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown(""))
    }

    func testCJKText() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("これはテストです。"))
    }

    func testCJKWithMarkdownSignals() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("## 概要\n\n- 項目1\n- 項目2"))
    }

    func testCodeSnippetWithFence() {
        let text = """
        Here's how to do it:

        ```python
        def hello():
            print("hello")
        ```

        That's all.
        """
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown(text))
    }

    func testTypicalAIChatAnswer() {
        let text = """
        ## How to sort an array in Swift

        You can use the `sorted()` method:

        ```swift
        let sorted = array.sorted()
        ```

        Or sort in place with `sort()`:

        1. Create the array
        2. Call `sort()`

        > Note: `sort()` mutates the original array.
        """
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown(text))
    }

    // MARK: - HTML structural elements helper

    func testHTMLWithTable() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructuralElements("<table><tr><td>x</td></tr></table>"))
    }

    func testHTMLWithPre() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructuralElements("<pre><code>x</code></pre>"))
    }

    func testHTMLWithImg() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructuralElements("<p>text <img src='x.png'></p>"))
    }

    func testHTMLWithoutStructure() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructuralElements("<p>Just <b>bold</b> text</p>"))
    }

    func testHTMLWithCodeInline() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructuralElements("<p>Use <code>foo</code></p>"))
    }
}
