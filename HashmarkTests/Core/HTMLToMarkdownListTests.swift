import XCTest
@testable import HashmarkCore

final class HTMLToMarkdownListTests: XCTestCase {

    private func convert(_ html: String) -> String {
        HTMLToMarkdown.convert(html) ?? ""
    }

    // MARK: - Code blocks inside list items

    func testCodeBlockInsideUnorderedListItem() {
        let html = """
        <ul>
        <li>Install the package:
        <pre><code class="language-bash">npm install foo</code></pre>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertEqual(md, """
        - Install the package:

          ```bash
          npm install foo
          ```
        """)
    }

    func testCodeBlockInsideOrderedListItem() {
        let html = """
        <ol>
        <li>First, run this:
        <pre><code class="language-swift">let x = 1
        let y = 2</code></pre>
        </li>
        <li>Then check the output.</li>
        </ol>
        """
        let md = convert(html)
        XCTAssertEqual(md, """
        1. First, run this:

           ```swift
           let x = 1
           let y = 2
           ```
        2. Then check the output.
        """)
    }

    func testMultipleCodeBlocksInOneItem() {
        let html = """
        <ol>
        <li><p>Compare these two:</p>
        <pre><code class="language-python">print("hello")</code></pre>
        <p>and</p>
        <pre><code class="language-python">print("world")</code></pre>
        </li>
        </ol>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("   ```python\n   print(\"hello\")\n   ```"), md)
        XCTAssertTrue(md.contains("   ```python\n   print(\"world\")\n   ```"), md)
        XCTAssertTrue(md.contains("1. Compare these two:"), md)
    }

    func testCodeBlockWithTildes() {
        let html = """
        <ul>
        <li>Example:
        <pre><code>Some ```backticks``` inside</code></pre>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("  ~~~\n  Some ```backticks``` inside\n  ~~~"), md)
    }

    // MARK: - Block quotes inside list items

    func testBlockQuoteInsideListItem() {
        let html = """
        <ul>
        <li>Someone said:
        <blockquote><p>This is important.</p></blockquote>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertEqual(md, """
        - Someone said:

          > This is important.
        """)
    }

    func testNestedBlockQuoteInOrderedList() {
        let html = """
        <ol start="3">
        <li>Key point:
        <blockquote><p>First line.</p><p>Second line.</p></blockquote>
        </li>
        </ol>
        """
        let md = convert(html)
        XCTAssertTrue(md.hasPrefix("3. Key point:"), md)
        XCTAssertTrue(md.contains("   > First line."), md)
        XCTAssertTrue(md.contains("   > Second line."), md)
    }

    // MARK: - Tables inside list items

    func testTableInsideListItem() {
        let html = """
        <ul>
        <li>Results:
        <table><tr><th>Name</th><th>Score</th></tr><tr><td>Alice</td><td>95</td></tr></table>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.hasPrefix("- Results:"), md)
        XCTAssertTrue(md.contains("  | Name"), md)
        XCTAssertTrue(md.contains("  | Alice"), md)
    }

    // MARK: - Nested lists

    func testNestedListsPreserveIndentation() {
        let html = """
        <ul>
        <li>Top
        <ul><li>Middle
        <ul><li>Deep</li></ul>
        </li></ul>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertEqual(md, """
        - Top
          - Middle
            - Deep
        """)
    }

    func testNestedListsWrappedInDivs() {
        let html = """
        <ul>
        <li><div>Item one</div>
        <div><ul><li>Sub item</li></ul></div>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- Item one"), md)
        XCTAssertTrue(md.contains("  - Sub item"), md)
    }

    func testOrderedInsideUnordered() {
        let html = """
        <ul>
        <li>Steps:
        <ol><li>Do A</li><li>Do B</li></ol>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertEqual(md, """
        - Steps:
          1. Do A
          2. Do B
        """)
    }

    // MARK: - Ordered list start attribute

    func testOrderedListWithStartAttribute() {
        let html = """
        <ol start="5"><li>Fifth</li><li>Sixth</li></ol>
        """
        let md = convert(html)
        XCTAssertEqual(md, "5. Fifth\n6. Sixth")
    }

    // MARK: - Task lists

    func testTaskListItems() {
        let html = """
        <ul>
        <li><input type="checkbox"> Unchecked task</li>
        <li><input type="checkbox" checked> Checked task</li>
        <li>Normal item</li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- [ ] Unchecked task"), md)
        XCTAssertTrue(md.contains("- [x] Checked task"), md)
        XCTAssertTrue(md.contains("- Normal item"), md)
    }

    func testTaskListWithCodeBlock() {
        let html = """
        <ul>
        <li><input type="checkbox"> Run this:
        <pre><code>make test</code></pre>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- [ ] Run this:"), md)
        XCTAssertTrue(md.contains("  ```\n  make test\n  ```"), md)
    }

    // MARK: - Loose lists (multiple paragraphs)

    func testLooseListMultipleParagraphs() {
        let html = """
        <ul>
        <li><p>First paragraph.</p><p>Second paragraph.</p></li>
        <li><p>Another item.</p></li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- First paragraph. Second paragraph.") || md.contains("- First paragraph."), md)
        XCTAssertTrue(md.contains("- Another item."), md)
    }

    // MARK: - Realistic chat-answer HTML

    func testChatGPTStyleNumberedStepsWithCode() {
        let html = """
        <ol>
        <li><p>Create a new file:</p>
        <pre><code class="language-swift">import Foundation

        struct App {
            let name: String
        }</code></pre>
        </li>
        <li><p>Add a main entry point:</p>
        <pre><code class="language-swift">@main
        struct Main {
            static func main() {
                print("Hello")
            }
        }</code></pre>
        </li>
        <li><p>Build and run with <code>swift build</code>.</p></li>
        </ol>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("1. Create a new file:"), md)
        XCTAssertTrue(md.contains("   ```swift"), md)
        XCTAssertTrue(md.contains("   import Foundation"), md)
        XCTAssertTrue(md.contains("   ```\n2."), md)
        XCTAssertTrue(md.contains("3. Build and run with `swift build`."), md)
    }

    func testClaudeStyleAnswerWithMixedBlocks() {
        let html = """
        <ol>
        <li><p>Here's the approach:</p>
        <blockquote><p>Important: always back up first.</p></blockquote>
        </li>
        <li><p>Run the migration:</p>
        <pre><code class="language-bash">python migrate.py --dry-run</code></pre>
        <p>If it looks good:</p>
        <pre><code class="language-bash">python migrate.py</code></pre>
        </li>
        </ol>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("1. Here's the approach:"), md)
        XCTAssertTrue(md.contains("   > Important: always back up first."), md)
        XCTAssertTrue(md.contains("2. Run the migration:"), md)
        XCTAssertTrue(md.contains("   ```bash\n   python migrate.py --dry-run\n   ```"), md)
        XCTAssertTrue(md.contains("   ```bash\n   python migrate.py\n   ```"), md)
    }

    // MARK: - Deep nesting

    func testThreeLevelNestedListWithCode() {
        let html = """
        <ul>
        <li>Level 1
        <ul>
        <li>Level 2
        <ul>
        <li>Level 3:
        <pre><code>deep code</code></pre>
        </li>
        </ul>
        </li>
        </ul>
        </li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- Level 1"), md)
        XCTAssertTrue(md.contains("  - Level 2"), md)
        XCTAssertTrue(md.contains("    - Level 3:"), md)
        XCTAssertTrue(md.contains("      ```\n      deep code\n      ```"), md)
    }

    // MARK: - Existing behavior: simple lists stay inline

    func testSimpleUnorderedList() {
        let html = "<ul><li>One</li><li>Two</li><li>Three</li></ul>"
        XCTAssertEqual(convert(html), "- One\n- Two\n- Three")
    }

    func testSimpleOrderedList() {
        let html = "<ol><li>First</li><li>Second</li></ol>"
        XCTAssertEqual(convert(html), "1. First\n2. Second")
    }

    func testParagraphWrappedSimpleItems() {
        let html = "<ul><li><p>One</p></li><li><p>Two</p></li></ul>"
        let md = convert(html)
        XCTAssertTrue(md.contains("- One"), md)
        XCTAssertTrue(md.contains("- Two"), md)
    }

    // MARK: - Existing RichPasteTests coverage (headless)

    func testFullConversionMatchesRichPasteExpectation() {
        let html = """
        <meta charset="utf-8"><h2>Title <em>here</em></h2><p>Some <b>bold</b>, <i>italic</i> and <a href="https://example.com/a b">a link</a>.
        Also <code>x*y</code> and <a href="javascript:alert(1)">bad</a>.</p>
        <ul><li>One</li><li>Two<ul><li>Nested</li></ul></li></ul><ol start="3"><li>Three</li></ol>
        <blockquote><p>Quoted</p></blockquote><pre><code class="language-swift">let a = 1
        let b = 2</code></pre><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>
        <p><span style="font-weight: 700">styled</span> <img src="https://example.com/i.png" alt="pic"><script>alert(1)</script></p>
        """
        XCTAssertTrue(HTMLToMarkdown.isRich(html))
        let md = convert(html)
        XCTAssertTrue(md.contains("## Title _here_"), md)
        XCTAssertTrue(md.contains("Some **bold**, _italic_ and [a link](https://example.com/a%20b)."), md)
        XCTAssertTrue(md.contains("`x*y`"), md)
        XCTAssertFalse(md.contains("javascript:"), md)
        XCTAssertTrue(md.contains("- One"), md)
        XCTAssertTrue(md.contains("- Two"), md)
        XCTAssertTrue(md.contains("  - Nested"), md)
        XCTAssertTrue(md.contains("3. Three"), md)
        XCTAssertTrue(md.contains("> Quoted"), md)
        XCTAssertTrue(md.contains("```swift"), md)
        XCTAssertTrue(md.contains("let a = 1"), md)
        XCTAssertTrue(md.contains("| A"), md)
        XCTAssertTrue(md.contains("**styled**"), md)
        XCTAssertTrue(md.contains("![pic](https://example.com/i.png)"), md)
        XCTAssertFalse(md.contains("alert"), md)
    }

    func testCodeEditorHTMLIsNotRich() {
        XCTAssertFalse(HTMLToMarkdown.isRich(#"<div style="color:#000"><span style="color:#00f">let</span> x = 1</div>"#))
    }

    // MARK: - Typed conversion results

    func testConvertForImportSuccess() {
        let result = HTMLToMarkdown.convertForImport("<h1>Hello</h1>")
        XCTAssertEqual(try result.get(), "# Hello")
    }

    func testConvertForImportEmpty() {
        XCTAssertEqual(HTMLToMarkdown.convertForImport("<p> </p>"), .failure(.empty))
    }

    func testConvertForImportTooLarge() {
        let huge = String(repeating: "x", count: HTMLToMarkdown.maxImportBytes + 1)
        XCTAssertEqual(HTMLToMarkdown.convertForImport(huge), .failure(.inputTooLarge))
    }

    func testPasteConvertStillReturnsNilForOversize() {
        let big = String(repeating: "x", count: HTMLToMarkdown.maxInputBytes + 1)
        XCTAssertNil(HTMLToMarkdown.convert(big))
    }

    // MARK: - HR inside list

    func testHorizontalRuleInsideList() {
        let html = """
        <ul>
        <li>Before
        <hr>
        </li>
        <li>After</li>
        </ul>
        """
        let md = convert(html)
        XCTAssertTrue(md.contains("- Before"), md)
        XCTAssertTrue(md.contains("---"), md)
        XCTAssertTrue(md.contains("- After"), md)
    }

    func testGoogleDocsWrapperIsNotBold() {
        let html = """
        <meta charset='utf-8'><b style="font-weight:normal;" id="docs-internal-guid-1"><h1 dir="ltr"><span style="font-size:20pt;font-weight:400;">Plan</span></h1><p dir="ltr"><span style="font-weight:700;">Goal:</span><span> ship.</span></p><ul><li dir="ltr"><p dir="ltr" role="presentation"><span>One</span></p></li><li dir="ltr"><p dir="ltr" role="presentation"><span>Two</span></p></li></ul></b>
        """
        XCTAssertEqual(HTMLToMarkdown.convert(html), "# Plan\n\n**Goal:** ship.\n\n- One\n- Two")
    }

    func testBoldWithNormalWeightStyleIsNotBold() {
        XCTAssertEqual(HTMLToMarkdown.convert("<p>a <b style=\"font-weight:normal\">b</b></p>"), "a b")
    }

    // MARK: - Line breaks

    func testBreakIsTwoSpacesNeverABackslash() {
        let md = convert("<p>first<br>second</p>")
        XCTAssertEqual(md, "first  \nsecond")
        XCTAssertFalse(md.contains("\\"))
    }

    func testBreakAtTheEdgesOfABlockIsDropped() {
        XCTAssertEqual(convert("<p>text<br></p><p><br>more</p>"), "text\n\nmore")
    }

    func testTwoBreaksAreAParagraphBreak() {
        XCTAssertEqual(convert("<p>one<br><br>two</p>"), "one\n\ntwo")
        XCTAssertEqual(convert("<p>one<br> <br>two</p>"), "one\n\ntwo")
    }

    func testBreakInsideAListItemKeepsTheItemIndentation() {
        XCTAssertEqual(convert("<ul><li>one<br>two</li><li>three</li></ul>"), "- one  \n  two\n- three")
    }

    func testBreakInAHeadingBecomesASpace() {
        XCTAssertEqual(convert("<h2>Big<br>title</h2>"), "## Big title")
    }
}
