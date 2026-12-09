import XCTest
@testable import HashmarkCore

final class RichTextExportTests: XCTestCase {

    // MARK: - HTML stripping

    func testNoDataSourcepos() {
        let output = RichTextExport.export(markdown: "# Hello")
        XCTAssertFalse(output.html.contains("data-sourcepos"))
    }

    func testNoClassAttribute() {
        let output = RichTextExport.export(markdown: "```swift\nlet x = 1\n```")
        XCTAssertFalse(output.html.contains("class="))
    }

    func testNoIdAttribute() {
        let output = RichTextExport.export(markdown: "# Heading")
        XCTAssertFalse(output.html.contains(" id="))
    }

    func testNoBorderRadius() {
        let output = RichTextExport.export(markdown: "# Hello\n\n> quote")
        XCTAssertFalse(output.html.contains("border-radius"))
    }

    // MARK: - Element mapping

    func testTablesBecomeTables() {
        let md = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        let output = RichTextExport.export(markdown: md)
        XCTAssertTrue(output.html.contains("<table"))
        XCTAssertTrue(output.html.contains("<th"))
        XCTAssertTrue(output.html.contains("<td"))
    }

    func testCodeBecomesPre() {
        let md = "```\ncode\n```"
        let output = RichTextExport.export(markdown: md)
        XCTAssertTrue(output.html.contains("<pre"))
        XCTAssertTrue(output.html.contains("<code"))
    }

    func testCodeLanguageDropped() {
        let md = "```python\nprint('hi')\n```"
        let output = RichTextExport.export(markdown: md)
        XCTAssertFalse(output.html.contains("python"))
        XCTAssertTrue(output.html.contains("print"))
    }

    func testTaskItemsAsCheckmarks() {
        let md = "- [x] done\n- [ ] todo"
        let output = RichTextExport.export(markdown: md)
        XCTAssertTrue(output.html.contains("☑"))
        XCTAssertTrue(output.html.contains("☐"))
        XCTAssertFalse(output.html.contains("checkbox"))
    }

    // MARK: - Inline styles

    func testHeadingHasInlineStyle() {
        let output = RichTextExport.export(markdown: "## Title")
        XCTAssertTrue(output.html.contains("font-weight: bold"))
        XCTAssertTrue(output.html.contains("font-size: 20px"))
    }

    func testBlockquoteHasLeftBorder() {
        let output = RichTextExport.export(markdown: "> quoted")
        XCTAssertTrue(output.html.contains("border-left"))
    }

    func testInlineCodeHasMonospace() {
        let output = RichTextExport.export(markdown: "Use `foo()` here.")
        XCTAssertTrue(output.html.contains("monospace"))
    }

    // MARK: - RTF output

    func testRTFParsesBack() {
        let output = RichTextExport.export(markdown: "**bold** and _italic_")
        XCTAssertFalse(output.rtfData.isEmpty)
        let attributed = NSAttributedString(rtf: output.rtfData, documentAttributes: nil)
        XCTAssertNotNil(attributed)
        let text = attributed?.string ?? ""
        XCTAssertTrue(text.contains("bold"))
        XCTAssertTrue(text.contains("italic"))
    }

    func testRTFHasBoldTrait() {
        let output = RichTextExport.export(markdown: "**bold text**")
        guard let attributed = NSAttributedString(rtf: output.rtfData, documentAttributes: nil) else {
            return XCTFail("RTF did not parse")
        }
        var foundBold = false
        attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            guard let font = value as? NSFont else { return }
            if font.fontDescriptor.symbolicTraits.contains(.bold) { foundBold = true }
        }
        XCTAssertTrue(foundBold, "RTF should contain bold text")
    }

    // MARK: - Pasteboard item

    func testPasteboardItemHasThreeTypes() {
        let output = RichTextExport.export(markdown: "Hello")
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        pb.clearContents()
        pb.writeObjects([RichTextExport.pasteboardItem(from: output)])
        XCTAssertNotNil(pb.string(forType: .html))
        XCTAssertNotNil(pb.data(forType: .rtf))
        XCTAssertNotNil(pb.string(forType: .string))
        pb.releaseGlobally()
    }

    func testPasteboardPlainTextIsMarkdownSource() {
        let md = "# Title\n\nSome text."
        let output = RichTextExport.export(markdown: md)
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        pb.clearContents()
        pb.writeObjects([RichTextExport.pasteboardItem(from: output)])
        XCTAssertEqual(pb.string(forType: .string), md)
        pb.releaseGlobally()
    }

    // MARK: - Round trip

    func testRoundTripSimple() {
        let md = "# Title\n\nSome **bold** text."
        let output = RichTextExport.export(markdown: md)
        let converted = HTMLToMarkdown.convert(output.html)
        XCTAssertNotNil(converted)
        XCTAssertTrue(converted?.contains("Title") == true)
        XCTAssertTrue(converted?.contains("bold") == true)
    }

    func testRoundTripTable() {
        let md = "| A | B |\n| --- | --- |\n| 1 | 2 |"
        let output = RichTextExport.export(markdown: md)
        let converted = HTMLToMarkdown.convert(output.html)
        XCTAssertNotNil(converted)
        XCTAssertTrue(converted?.contains("|") == true)
    }

    func testRoundTripCodeBlock() {
        let md = "```\nlet x = 1\n```"
        let output = RichTextExport.export(markdown: md)
        let converted = HTMLToMarkdown.convert(output.html)
        XCTAssertNotNil(converted)
        XCTAssertTrue(converted?.contains("let x = 1") == true)
    }

    // MARK: - Images

    func testRemoteImageStaysInHTML() {
        let md = "![photo](https://example.com/img.png)"
        let output = RichTextExport.export(markdown: md)
        XCTAssertTrue(output.html.contains("https://example.com/img.png"))
    }

    func testLocalImageReplacedByAlt() {
        let md = "![diagram](images/fig.png)"
        let output = RichTextExport.export(markdown: md)
        XCTAssertFalse(output.html.contains("images/fig.png"))
        XCTAssertTrue(output.html.contains("diagram"))
    }

    func testLocalImageEmbeddedFromDocumentFolder() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hashmark-rte-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // 1×1 PNG.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: dir.appendingPathComponent("dot.png"))

        let output = RichTextExport.html(markdown: "![dot](dot.png)", baseDirectory: dir)
        XCTAssertTrue(output.contains("data:image/png;base64,"), output)
        XCTAssertTrue(output.contains(png.base64EncodedString()), output)
        XCTAssertFalse(output.contains("dot.png"), output)
    }

    func testUnreadableLocalImageFallsBackToAlt() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hashmark-rte-\(UUID().uuidString)", isDirectory: true)
        let output = RichTextExport.html(markdown: "![missing](nope.png)", baseDirectory: dir)
        XCTAssertFalse(output.contains("data:image"), output)
        XCTAssertFalse(output.contains("nope.png"), output)
        XCTAssertTrue(output.contains("missing"), output)
    }

    func testLocalImageOutsideFolderFallsBackToAlt() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hashmark-rte-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: dir.appendingPathComponent("dot.png"))

        // A sibling folder is outside the document folder even after `..` is normalized.
        let sibling = dir.deletingLastPathComponent().appendingPathComponent("hashmark-rte-out-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sibling) }
        try png.write(to: sibling.appendingPathComponent("dot.png"))

        let output = RichTextExport.html(markdown: "![escape](../\(sibling.lastPathComponent)/dot.png)", baseDirectory: dir)
        XCTAssertFalse(output.contains("data:image"), output)
        XCTAssertTrue(output.contains("escape"), output)
    }

    // MARK: - Mermaid and math

    func testMermaidStaysAsSourceCodeBlock() {
        let source = "graph TD\n  A --> B"
        let output = RichTextExport.html(markdown: "```mermaid\n\(source)\n```")
        XCTAssertTrue(output.contains("<pre"), output)
        XCTAssertTrue(output.contains("<code"), output)
        XCTAssertTrue(output.contains("graph TD"), output)
        XCTAssertTrue(output.contains("A --&gt; B") || output.contains("A --> B"), output)
        XCTAssertFalse(output.contains("mdr-diagram"), output)
        XCTAssertFalse(output.contains("data-diagram-key"), output)
        XCTAssertFalse(output.contains("language-mermaid"), output)
    }

    func testInlineMathStaysAsTeXInCode() {
        let output = RichTextExport.html(markdown: "Energy is $E = mc^2$ here.")
        XCTAssertTrue(output.contains("<code"), output)
        XCTAssertTrue(output.contains("E = mc^2"), output)
        XCTAssertFalse(output.contains("katex"), output)
        XCTAssertFalse(output.contains("data-tex"), output)
        XCTAssertFalse(output.contains("mdr-math"), output)
    }

    func testDisplayMathStaysAsTeXInCode() {
        // `$$…$$` is a math placeholder (`data-tex`), not a fenced code block. Copy-out
        // keeps the TeX in a code span (spec 5.4); KaTeX markup does not travel.
        let output = RichTextExport.html(markdown: "$$\nx + y\n$$")
        XCTAssertTrue(output.contains("<code"), output)
        XCTAssertTrue(output.contains("x + y"), output)
        XCTAssertFalse(output.contains("katex"), output)
        XCTAssertFalse(output.contains("data-tex"), output)
        XCTAssertFalse(output.contains("mdr-math"), output)
    }

    // MARK: - Links

    func testLinksPreserved() {
        let md = "[Example](https://example.com)"
        let output = RichTextExport.export(markdown: md)
        XCTAssertTrue(output.html.contains("href"))
        XCTAssertTrue(output.html.contains("https://example.com"))
    }

    // MARK: - Empty

    func testEmptyMarkdown() {
        let output = RichTextExport.export(markdown: "")
        XCTAssertTrue(output.html.isEmpty || output.html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertEqual(output.plainText, "")
    }
}
