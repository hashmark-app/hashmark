import XCTest
import Compression
@testable import HashmarkCore

final class DocxImporterTests: XCTestCase {

    func testBasicParagraph() throws {
        let docx = TestDocxBuilder()
        docx.addParagraph("Hello, world!")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("Hello, world!"))
    }

    func testHeadingByStyle() throws {
        let docx = TestDocxBuilder()
        docx.addHeading("Introduction", level: 1)
        docx.addParagraph("Some text.")
        docx.addHeading("Details", level: 2)
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("# Introduction"), result.markdown)
        XCTAssertTrue(result.markdown.contains("## Details"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Some text."), result.markdown)
    }

    func testBoldAndItalic() throws {
        let docx = TestDocxBuilder()
        docx.addParagraphWithRuns([
            .init(text: "Normal "),
            .init(text: "bold", bold: true),
            .init(text: " and "),
            .init(text: "italic", italic: true),
            .init(text: " text."),
        ])
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("**bold**"), result.markdown)
        XCTAssertTrue(result.markdown.contains("_italic_"), result.markdown)
    }

    func testHyperlink() throws {
        let docx = TestDocxBuilder()
        docx.addHyperlink(text: "Click here", url: "https://example.com")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("[Click here](https://example.com)"), result.markdown)
    }

    func testBulletList() throws {
        let docx = TestDocxBuilder()
        docx.addListItem("First", numId: "1", level: 0, format: "bullet")
        docx.addListItem("Second", numId: "1", level: 0, format: "bullet")
        docx.addListItem("Nested", numId: "1", level: 1, format: "bullet")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("- First"), result.markdown)
        XCTAssertTrue(result.markdown.contains("- Second"), result.markdown)
        XCTAssertTrue(result.markdown.contains("  - Nested"), result.markdown)
    }

    func testNumberedList() throws {
        let docx = TestDocxBuilder()
        docx.addListItem("Step one", numId: "2", level: 0, format: "decimal")
        docx.addListItem("Step two", numId: "2", level: 0, format: "decimal")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("1. Step one"), result.markdown)
        XCTAssertTrue(result.markdown.contains("1. Step two"), result.markdown)
    }

    func testLinkInsideParagraphOnlyWrapsLinkText() throws {
        let docx = TestDocxBuilder()
        docx.addParagraphWithLink(before: "Read the ", linkText: "docs", url: "https://example.com", after: " first.")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("Read the [docs](https://example.com) first."), result.markdown)
    }

    func testListFollowedByParagraphHasBlankLine() throws {
        let docx = TestDocxBuilder()
        docx.addListItem("One", numId: "1", level: 0, format: "bullet")
        docx.addListItem("Two", numId: "1", level: 0, format: "bullet")
        docx.addParagraph("After the list.")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("- Two\n\nAfter the list."), result.markdown)
    }

    func testBulletListFollowedByNumberedListAreSeparateLists() throws {
        let docx = TestDocxBuilder()
        docx.addListItem("Bullet", numId: "1", level: 0, format: "bullet")
        docx.addListItem("First", numId: "2", level: 0, format: "decimal")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("- Bullet\n\n1. First"), result.markdown)
    }

    func testBlockQuoteStyle() throws {
        let docx = TestDocxBuilder()
        docx.addStyledParagraph("Quoted words.", style: "BlockText")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("> Quoted words."), result.markdown)
    }

    func testTable() throws {
        let docx = TestDocxBuilder()
        docx.addTable([["Name", "Score"], ["Alice", "95"], ["Bob", "87"]])
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertTrue(result.markdown.contains("| Name"), result.markdown)
        XCTAssertTrue(result.markdown.contains("| Alice"), result.markdown)
        XCTAssertTrue(result.markdown.contains("| ---"), result.markdown)
    }

    func testImageCounting() throws {
        let docx = TestDocxBuilder()
        docx.addParagraph("Before image.")
        docx.addImageParagraph()
        docx.addImageParagraph()
        docx.addParagraph("After images.")
        let result = try DocxImporter.convert(docx.build()).get()
        XCTAssertEqual(result.notes, [.skippedImages(2)])
        XCTAssertTrue(result.markdown.contains("Before image."))
        XCTAssertTrue(result.markdown.contains("After images."))
    }

    func testEmptyDocumentFails() {
        let docx = TestDocxBuilder()
        let result = DocxImporter.convert(docx.build())
        if case .failure(let error) = result {
            XCTAssertEqual(error, .empty)
        } else {
            XCTFail("Expected empty failure")
        }
    }

    func testCorruptDataFails() {
        let result = DocxImporter.convert(Data("not a docx".utf8))
        if case .failure(let error) = result {
            XCTAssertEqual(error, .corrupt)
        } else {
            XCTFail("Expected corrupt failure")
        }
    }
}

final class TestDocxBuilder {
    struct Run {
        let text: String
        var bold = false
        var italic = false
    }

    private var bodyXML = ""
    private var numberingLevels: [String: [Int: String]] = [:]
    private var relationships: [(id: String, target: String)] = []
    private var relCounter = 1

    func addParagraph(_ text: String) {
        bodyXML += "<w:p><w:r><w:t>\(esc(text))</w:t></w:r></w:p>"
    }

    func addParagraphWithRuns(_ runs: [Run]) {
        bodyXML += "<w:p>"
        for run in runs {
            bodyXML += "<w:r>"
            if run.bold || run.italic {
                bodyXML += "<w:rPr>"
                if run.bold { bodyXML += "<w:b/>" }
                if run.italic { bodyXML += "<w:i/>" }
                bodyXML += "</w:rPr>"
            }
            bodyXML += "<w:t xml:space=\"preserve\">\(esc(run.text))</w:t></w:r>"
        }
        bodyXML += "</w:p>"
    }

    func addHeading(_ text: String, level: Int) {
        bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"Heading\(level)\"/></w:pPr><w:r><w:t>\(esc(text))</w:t></w:r></w:p>"
    }

    func addHyperlink(text: String, url: String) {
        let rId = "rId\(relCounter)"
        relCounter += 1
        relationships.append((id: rId, target: url))
        bodyXML += "<w:p><w:hyperlink r:id=\"\(rId)\"><w:r><w:t>\(esc(text))</w:t></w:r></w:hyperlink></w:p>"
    }

    func addListItem(_ text: String, numId: String, level: Int, format: String) {
        numberingLevels[numId, default: [:]][level] = format
        bodyXML += """
        <w:p><w:pPr><w:numPr><w:ilvl w:val="\(level)"/><w:numId w:val="\(numId)"/></w:numPr></w:pPr>\
        <w:r><w:t>\(esc(text))</w:t></w:r></w:p>
        """
    }

    func addStyledParagraph(_ text: String, style: String) {
        bodyXML += "<w:p><w:pPr><w:pStyle w:val=\"\(style)\"/></w:pPr><w:r><w:t>\(esc(text))</w:t></w:r></w:p>"
    }

    func addParagraphWithLink(before: String, linkText: String, url: String, after: String) {
        let rId = "rId\(relCounter)"
        relCounter += 1
        relationships.append((id: rId, target: url))
        bodyXML += """
        <w:p><w:r><w:t xml:space="preserve">\(esc(before))</w:t></w:r>\
        <w:hyperlink r:id="\(rId)"><w:r><w:t>\(esc(linkText))</w:t></w:r></w:hyperlink>\
        <w:r><w:t>\(esc(after))</w:t></w:r></w:p>
        """
    }

    func addTable(_ rows: [[String]]) {
        bodyXML += "<w:tbl>"
        for row in rows {
            bodyXML += "<w:tr>"
            for cell in row {
                bodyXML += "<w:tc><w:p><w:r><w:t>\(esc(cell))</w:t></w:r></w:p></w:tc>"
            }
            bodyXML += "</w:tr>"
        }
        bodyXML += "</w:tbl>"
    }

    func addImageParagraph() {
        bodyXML += "<w:p><w:r><w:drawing><wp:inline><a:graphic/></wp:inline></w:drawing></w:r></w:p>"
    }

    func build() -> Data {
        let doc = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" \
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">\
        <w:body>\(bodyXML)</w:body></w:document>
        """

        var stylesBody = ""
        for level in 1...6 {
            stylesBody += """
            <w:style w:type="paragraph" w:styleId="Heading\(level)">\
            <w:name w:val="heading \(level)"/>\
            <w:pPr><w:outlineLvl w:val="\(level - 1)"/></w:pPr>\
            </w:style>
            """
        }
        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\(stylesBody)</w:styles>
        """

        var numberingBody = ""
        for (numId, levels) in numberingLevels {
            // Word writes abstractNum ids and num ids from separate counters, so keep them different.
            numberingBody += "<w:abstractNum w:abstractNumId=\"9\(numId)\">"
            for (level, format) in levels.sorted(by: { $0.key < $1.key }) {
                numberingBody += "<w:lvl w:ilvl=\"\(level)\"><w:numFmt w:val=\"\(format)\"/></w:lvl>"
            }
            numberingBody += "</w:abstractNum>"
        }
        for numId in numberingLevels.keys {
            numberingBody += "<w:num w:numId=\"\(numId)\"><w:abstractNumId w:val=\"9\(numId)\"/></w:num>"
        }
        let numbering = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">\(numberingBody)</w:numbering>
        """

        var relsBody = ""
        for rel in relationships {
            relsBody += "<Relationship Id=\"\(rel.id)\" Target=\"\(rel.target)\" TargetMode=\"External\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\"/>"
        }
        let rels = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(relsBody)</Relationships>
        """

        let zip = ZipBuilder()
        zip.addStored(path: "word/document.xml", data: Data(doc.utf8))
        zip.addStored(path: "word/styles.xml", data: Data(styles.utf8))
        zip.addStored(path: "word/numbering.xml", data: Data(numbering.utf8))
        zip.addStored(path: "word/_rels/document.xml.rels", data: Data(rels.utf8))
        return zip.build()
    }

    private func esc(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
