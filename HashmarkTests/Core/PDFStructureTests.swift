import XCTest
import AppKit
import CoreGraphics
import PDFKit
@testable import HashmarkCore

/// Structure inferred from where lines sit and what font they are set in: headings, wrapped
/// paragraphs, lists, running headers and footers. The PDFs are drawn here, line by line.
final class PDFStructureTests: XCTestCase {

    private func markdown(_ pages: [[PDFLayoutItem]]) throws -> String {
        try PDFImporter.convert(data: makeLayoutPDF(pages: pages)).get().markdown
    }

    private let p1 = "The quarterly numbers came in above plan across every region, and the team"
    private let p2 = "expects the same trend to continue through the end of the year."

    // MARK: Headings

    func testSizesBecomeHeadingLevels() throws {
        let md = try markdown([[
            .line("Annual Review", size: 28), .gap,
            .line("Highlights", size: 20), .gap,
            .line(p1), .line(p2), .gap,
            .line("Details", size: 20), .gap,
            .line(p1), .line(p2),
        ]])
        XCTAssertEqual(md, "# Annual Review\n\n## Highlights\n\n\(p1) \(p2)\n\n## Details\n\n\(p1) \(p2)")
    }

    func testBoldShortLineIsAHeadingOneBelowTheSizedOnes() throws {
        let md = try markdown([[
            .line("Report", size: 24), .gap,
            .line("Scope", bold: true), .gap,
            .line(p1), .line(p2),
        ]])
        XCTAssertEqual(md, "# Report\n\n## Scope\n\n\(p1) \(p2)")
    }

    func testBoldLineAloneIsAHeadingEvenWithoutLargerText() throws {
        let md = try markdown([[.line("Scope", bold: true), .gap, .line(p1), .line(p2)]])
        XCTAssertEqual(md, "## Scope\n\n\(p1) \(p2)")
    }

    func testABoldParagraphIsNotAStackOfHeadings() throws {
        let md = try markdown([[
            .line("Warning", size: 24), .gap,
            .line("This whole paragraph is set in bold type so it", bold: true),
            .line("wraps over three lines and must stay a paragraph", bold: true),
            .line("instead of turning into headings.", bold: true), .gap,
            .line(p1), .line(p2),
        ]])
        XCTAssertFalse(md.contains("## This"), md)
        XCTAssertTrue(md.contains("# Warning"), md)
    }

    func testSameSizeTextHasNoHeadings() throws {
        let md = try markdown([[.line(p1), .line(p2), .gap, .line("A second paragraph of the same size and weight.")]])
        XCTAssertFalse(md.contains("#"), md)
    }

    func testAHeadingThatWrapsIsOneHeading() throws {
        let md = try markdown([[
            .line("A Very Long Title That Needs", size: 24), .line("Two Lines", size: 24), .gap,
            .line(p1), .line(p2),
        ]])
        XCTAssertTrue(md.hasPrefix("# A Very Long Title That Needs Two Lines\n\n"), md)
    }

    func testThreeHeadingLevelsFromThreeSizes() throws {
        let md = try markdown([[
            .line("One", size: 30), .gap, .line("Two", size: 22), .gap, .line("Three", size: 17), .gap, .line(p1), .line(p2),
        ]])
        XCTAssertTrue(md.hasPrefix("# One\n\n## Two\n\n### Three\n\n"), md)
    }

    // MARK: Paragraphs

    func testWrappedLinesAreRejoinedAndHyphenationIsRemoved() throws {
        let md = try markdown([[
            .line("The report describes the implemen-"), .line("tation of the new importer in detail."),
            .gap, .line("Second paragraph stands alone."),
        ]])
        XCTAssertEqual(md, "The report describes the implementation of the new importer in detail.\n\nSecond paragraph stands alone.")
    }

    func testAHyphenBeforeACapitalIsKept() throws {
        let md = try markdown([[.line("We compared the Pre-"), .line("Release build with the final one today.")]])
        XCTAssertTrue(md.contains("Pre- Release"), md)
    }

    func testAnIndentedLineStartsAParagraph() throws {
        let md = try markdown([[
            .line(p1), .line(p2), .line("The next paragraph begins with an indent and runs on to the next", x: 90), .line("line, which is flush with the margin again."),
        ]])
        XCTAssertEqual(md, "\(p1) \(p2)\n\nThe next paragraph begins with an indent and runs on to the next line, which is flush with the margin again.")
    }

    func testAParagraphRunsAcrossAPageBreak() throws {
        let md = try markdown([
            [.line("A paragraph that is cut by the end of the page and carries on with"), .line("a lowercase word to start the next page")],
            [.line("and then it finishes here on the following page.")],
        ])
        XCTAssertTrue(md.contains("with a lowercase word to start the next page and then it finishes here on the following page."), md)
    }

    func testMarkdownLookingTextIsEscapedAtTheLineStart() throws {
        let md = try markdown([[.line("# of widgets sold this quarter was higher"), .gap, .line("2024. was a good year for the team overall")]])
        XCTAssertTrue(md.hasPrefix("\\# of widgets"), md)
        XCTAssertTrue(md.contains("2024\\. was"), md)
    }

    // MARK: Lists

    func testBulletsAndNumbersBecomeLists() throws {
        let md = try markdown([[
            .line("Shipping list", size: 20), .gap,
            .line("• Paste"), .line("• Copy out"), .gap,
            .line("1. First"), .line("2. Second"),
        ]])
        XCTAssertEqual(md, "# Shipping list\n\n- Paste\n- Copy out\n\n1. First\n2. Second")
    }

    func testAWrappedListItemIsOneItem() throws {
        let md = try markdown([[
            .line("• An item that is long enough that it wraps onto a second line in the page"),
            .line("and continues here", x: 90),
            .line("• Short"),
        ]])
        XCTAssertEqual(md, "- An item that is long enough that it wraps onto a second line in the page and continues here\n- Short")
    }

    func testNestedBulletsIndent() throws {
        let md = try markdown([[.line("• Parent"), .line("• Child", x: 100), .line("• Sibling")]])
        XCTAssertEqual(md, "- Parent\n  - Child\n- Sibling")
    }

    func testANumberThatDoesNotCountUpIsNotAList() throws {
        let md = try markdown([[.line("It was released in the spring of the year"), .line("7. and then nothing else happened for a while")]])
        XCTAssertFalse(md.contains("\n7. "), md)
    }

    // MARK: Running headers, footers, page numbers

    func testRepeatedHeadersFootersAndPageNumbersAreDropped() throws {
        var pages: [[PDFLayoutItem]] = []
        for n in 1...4 {
            pages.append([
                .at("Acme Corp Confidential", y: 760), .line("Body text for page \(n) that is unique to this page of the file."),
                .at("Page \(n) of 4", y: 40),
            ])
        }
        let md = try markdown(pages)
        XCTAssertFalse(md.contains("Acme"), md)
        XCTAssertFalse(md.contains("Page 1 of"), md)
        for n in 1...4 { XCTAssertTrue(md.contains("Body text for page \(n)"), md) }
    }

    func testANumberInTheMiddleOfAPageIsContent() throws {
        let md = try markdown([[.line("The total came to"), .gap, .line("42"), .gap, .line("across the whole region this year.")]])
        XCTAssertTrue(md.contains("42"), md)
    }

    func testAMarginLineThatDoesNotRepeatIsKept() throws {
        var pages: [[PDFLayoutItem]] = []
        for n in 1...4 { pages.append([.line("Content \(n) of the document is here."), .at(n == 2 ? "Footnote: see appendix" : "Footer \(n)", y: 40)]) }
        let md = try markdown(pages)
        XCTAssertTrue(md.contains("Footnote: see appendix"), md)
    }

    // MARK: Structure on its own

    func testPDFStructureOnLines() {
        let context = PDFStructure.Context(bodySize: 12, headingSizes: [24])
        let lines = [
            PDFLine("Title", y: 700, size: 24), PDFLine("Some text on a line", y: 670), PDFLine("and its wrap", y: 655),
        ]
        XCTAssertEqual(PDFStructure.blocks(for: lines, context: context),
                       [.heading(1, "Title"), .paragraph("Some text on a line and its wrap")])
    }

    func testStrayGlyphsAndRightToLeftTextAreNotHeadings() {
        XCTAssertFalse(PDFStructure.canBeHeading("ﻣ"))
        XCTAssertFalse(PDFStructure.canBeHeading("وأي شيء"))
        XCTAssertFalse(PDFStructure.canBeHeading("שלום עולם"))
        XCTAssertFalse(PDFStructure.canBeHeading("–"))
        XCTAssertTrue(PDFStructure.canBeHeading("Introduction"))
        XCTAssertTrue(PDFStructure.canBeHeading("概要"))
    }

    func testPageNumberForms() {
        for text in ["12", "Page 3", "page 3 of 10", "3 of 10", "- 4 -", "– 4 –"] { XCTAssertTrue(PDFStructure.isPageNumber(text), text) }
        for text in ["Chapter 3", "3 apples", "Page three"] { XCTAssertFalse(PDFStructure.isPageNumber(text), text) }
    }

    func testHeadersThatAlternateBetweenLeftAndRightPagesAreDropped() throws {
        var pages: [[PDFLayoutItem]] = []
        for n in 1...8 {
            pages.append([
                .at(n % 2 == 0 ? "Jane Author - example.com" : "The Big Book of Examples", y: 760),
                .line("Body text for page \(n) that is unique to this page of the file."),
            ])
        }
        let md = try markdown(pages)
        XCTAssertFalse(md.contains("Jane Author"), md)
        XCTAssertFalse(md.contains("Big Book"), md)
        for n in 1...8 { XCTAssertTrue(md.contains("Body text for page \(n)"), md) }
    }

    // MARK: Bold lines

    func testABoldQuestionIsAHeading() throws {
        let md = try markdown([[
            .line(p1), .line(p2), .gap,
            .line("What is an MEL?", bold: true), .gap,
            .line("MEL stands for minimum equipment list, and it is the equipment that is"),
            .line("allowed to be broken and the aircraft can still fly."),
        ]])
        XCTAssertTrue(md.contains("## What is an MEL?"), md)
    }

    func testABoldLineInTheMiddleOfAParagraphIsNotAHeading() throws {
        let md = try markdown([[
            .line("The chart begins at 01Z every day and is updated every 3 hours,"),
            .line("HOWEVER, it is only valid at the time the chart", bold: true),
            .line("was issued and it says nothing about later changes."),
        ]])
        XCTAssertFalse(md.contains("#"), md)
        XCTAssertTrue(md.contains("3 hours, HOWEVER, it is only valid at the time the chart was issued"), md)
    }

    func testABoldLineThatGoesOnInLowercaseIsNotAHeading() throws {
        let md = try markdown([[
            .line("- Most aircraft have a ditching checklist. If not it"), .gap,
            .line("typically consists of open the doors and brace", bold: true), .gap,
            .line(p1),
        ]])
        XCTAssertFalse(md.contains("#"), md)
    }

    // MARK: Tables of contents

    func testDotLeadersAndTheirPageNumbersAreRemoved() {
        XCTAssertEqual(PDFStructure.removingLeader("Chapter 2 Aeromedical Factors ......... 27"), "Chapter 2 Aeromedical Factors")
        XCTAssertEqual(PDFStructure.removingLeader("Cross Country Flight .........Planning 120"), "Cross Country Flight Planning")
        XCTAssertEqual(PDFStructure.removingLeader("............................"), "")
        XCTAssertEqual(PDFStructure.removingLeader("An ordinary sentence. It ends here."), "An ordinary sentence. It ends here.")
        XCTAssertEqual(PDFStructure.removingLeader("Version 1.2.3 of the app"), "Version 1.2.3 of the app")
    }

    func testTwoContentsEntriesAreNotMergedIntoOneHeading() throws {
        let md = try markdown([[
            .line("Acknowledgments 18", size: 24),
            .line("About the Author and About This Book", size: 24), .gap,
            .line(p1), .line(p2),
        ]])
        XCTAssertTrue(md.contains("# Acknowledgments 18\n\n# About the Author and About This Book"), md)
    }

    func testPiecesOfOneLineArePutBackTogether() {
        // A section number in a hanging indent and its title, reported as two pieces.
        let joined = PDFStructure.joiningPiecesOnOneLine([
            PDFLine("2.1", x: 90, maxX: 104, y: 598, size: 10, bold: true),
            PDFLine("Permitted Uses and Restrictions", x: 126, maxX: 370, y: 598, size: 10, bold: true),
            PDFLine("Body text on the next line", x: 90, maxX: 500, y: 586, size: 10),
        ])
        XCTAssertEqual(joined.map(\.text), ["2.1 Permitted Uses and Restrictions", "Body text on the next line"])
        XCTAssertTrue(joined[0].bold)
    }

    func testColumnsOfATableStayApart() {
        let joined = PDFStructure.joiningPiecesOnOneLine([
            PDFLine("Afghanistan", x: 72, maxX: 130, y: 500),
            PDFLine("Estonia", x: 300, maxX: 340, y: 500),
        ])
        XCTAssertEqual(joined.count, 2)
    }

    func testASectionLabelIsRecognised() {
        for label in ["2.", "2.1", "3.3.1", "(a)", "(iii)", "B."] { XCTAssertTrue(PDFStructure.isSectionLabel(label), label) }
        for other in ["Section", "2024", "Hello."] { XCTAssertFalse(PDFStructure.isSectionLabel(other), other) }
        XCTAssertTrue(PDFStructure.startsWithALabel("A. Documented APIs"))
        XCTAssertFalse(PDFStructure.startsWithALabel("Apple Developer"))
    }

    func testLeadersAtTheStartOfAContentsEntryAreRemoved() {
        XCTAssertEqual(PDFStructure.removingLeader(".....What documents are required aboard the aircraft. 23"), "What documents are required aboard the aircraft.")
        XCTAssertEqual(PDFStructure.removingLeader("Total 23"), "Total 23")
    }

    // MARK: Before and after on the sample report

    func testTheSampleReportKeepsItsStructure() throws {
        // report-text.pdf from the manual checks: a 28 pt title, a 20 pt heading, 14 pt body.
        let md = try markdown([[
            .line("Annual Review", size: 28), .gap,
            .line("Revenue grew twelve percent across all regions this year, driven by", size: 14),
            .line("strong demand in Europe.", size: 14), .gap,
            .line("Highlights", size: 20), .gap,
            .line("The team shipped three major releases and reduced support tickets by", size: 14),
            .line("thirty percent.", size: 14),
        ]])
        XCTAssertEqual(md, """
        # Annual Review

        Revenue grew twelve percent across all regions this year, driven by strong demand in Europe.

        ## Highlights

        The team shipped three major releases and reduced support tickets by thirty percent.
        """)
    }
}

// MARK: - Drawing

enum PDFLayoutItem {
    case line(String, size: CGFloat = 12, bold: Bool = false, x: CGFloat = 72)
    case gap
    case at(String, y: CGFloat, size: CGFloat = 12)
}

func makeLayoutPDF(pages: [[PDFLayoutItem]]) -> Data {
    let data = NSMutableData()
    guard let consumer = CGDataConsumer(data: data as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return Data() }
    for page in pages {
        var rect = CGRect(x: 0, y: 0, width: 612, height: 792)
        context.beginPage(mediaBox: &rect)
        var y: CGFloat = 660
        func draw(_ text: String, size: CGFloat, bold: Bool, x: CGFloat, y: CGFloat) {
            let font = NSFont(name: bold ? "Helvetica-Bold" : "Helvetica", size: size)!
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black]))
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, context)
        }
        for item in page {
            switch item {
            case .gap: y -= 10
            case .line(let text, let size, let bold, let x):
                draw(text, size: size, bold: bold, x: x, y: y)
                y -= size * 1.3
            case .at(let text, let atY, let size):
                draw(text, size: size, bold: false, x: 72, y: atY)
            }
        }
        context.endPage()
    }
    context.closePDF()
    return data as Data
}
