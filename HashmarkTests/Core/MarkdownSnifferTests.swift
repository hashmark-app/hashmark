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

    func testOneColumnTableDelimiter() {
        XCTAssertTrue(MarkdownSniffer.looksLikeMarkdown("| A |\n| --- |\n| a |"))
    }

    func testHorizontalRuleIsNotATable() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("A sentence.\n\n---\n\nAnother sentence."))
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

    // MARK: - False: the same signal repeated is still one kind

    func testTwoHeadingsAreOneSignal() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("# One\n\nSome prose.\n\n## Two"))
    }

    func testTwoQuotesAreOneSignal() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("> first thought\n>\n> second thought"))
    }

    func testTwoBoldSpansAreOneSignal() {
        XCTAssertFalse(MarkdownSniffer.looksLikeMarkdown("This is **one** word and **another** word."))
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

    func testHTMLWithCodeInlineIsNotStructural() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructuralElements("<p>Use <code>foo</code></p>"))
    }

    func testHTMLTagMustBeARealTag() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructuralElements("<p>see &lt;table later</p>"))
        XCTAssertFalse(MarkdownSniffer.htmlHasStructuralElements("<p>not <imgx src='nope'></p>"))
        XCTAssertTrue(MarkdownSniffer.htmlHasStructuralElements("<IMG SRC=\"x.png\" alt=\"a\">"))
    }

    // MARK: - Structure missing from the plain text (spec 5.2)

    func testTableMissingWhenPlainHasNoDelimiter() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<table><tr><td>a</td></tr></table>", "just words"))
    }

    func testTablePresentWhenPlainHasDelimiter() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<table><tr><td>a</td></tr></table>", "| A |\n| --- |\n| a |"))
    }

    func testPipeInProseDoesNotCoverATable() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<table><tr><td>a</td></tr></table>", "a | b in a sentence"))
    }

    func testPreMissingWhenPlainHasNoFence() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<pre><code>let x = 1</code></pre>", "let x = 1"))
    }

    func testPrePresentWhenPlainHasFence() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<pre>code</pre>", "```\ncode\n```"))
    }

    func testIndentedBackticksAreNotAFence() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<pre>code</pre>", "use ```inline``` here"))
    }

    func testImageMissingWhenPlainHasNoMarkdownImage() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<p>text <img src='x.png'></p>", "text"))
    }

    func testImagePresentWhenPlainHasMarkdownImage() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<p><img src='x.png'></p>", "![diagram](images/x.png)"))
    }

    func testTableDoesNotExcuseAMissingImage() {
        XCTAssertTrue(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<table><tr><td>a</td></tr></table><img src='x.png'>", "| A |\n| --- |\n| a |"))
    }

    func testInlineCodeAloneIsNotMissingStructure() {
        XCTAssertFalse(MarkdownSniffer.htmlHasStructureMissingFromPlainText(
            "<p>Use <code>foo</code> here</p>", "Use foo here"))
    }
}
