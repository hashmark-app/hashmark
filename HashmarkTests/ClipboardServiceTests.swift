import AppKit
import XCTest
@testable import Hashmark

final class ClipboardServiceTests: XCTestCase {
    private func pasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: .init(UUID().uuidString))
        board.clearContents()
        addTeardownBlock { board.releaseGlobally() }
        return board
    }

    func testCopyAsRichTextWritesOneItemAndLeavesSelectionAlone() throws {
        let selection = pasteboard(), clipboard = pasteboard()
        selection.setString("# Heading", forType: .string)
        XCTAssertNil(ClipboardService.copyAsRichText(from: selection, to: clipboard))
        XCTAssertEqual(selection.string(forType: .string), "# Heading")
        XCTAssertNil(selection.availableType(from: [.html]))
        let items = try XCTUnwrap(clipboard.pasteboardItems)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.string(forType: .string), "# Heading")
        XCTAssertTrue(try XCTUnwrap(item.string(forType: .html)).contains("<h1"))
        let rtf = try XCTUnwrap(item.data(forType: .rtf))
        XCTAssertTrue(try XCTUnwrap(NSAttributedString(rtf: rtf, documentAttributes: nil)).string.contains("Heading"))
    }

    func testConvertPrefersHTMLAndReturnsTheClipboardResult() {
        let selection = pasteboard(), clipboard = pasteboard()
        selection.setString("Title", forType: .string)
        selection.setString("<h2>Title</h2>", forType: .html)
        XCTAssertNil(ClipboardService.convertToMarkdown(from: selection, to: clipboard))
        XCTAssertEqual(clipboard.string(forType: .string), "## Title")
        // Clipboard-only: the request pasteboard (the selection) is left alone.
        XCTAssertEqual(selection.string(forType: .string), "Title")
    }

    func testUnusableHTMLFallsBackToRTFThenPlainText() {
        let selection = pasteboard()
        selection.setString("<script>ignored()</script>", forType: .html)
        selection.setData(Data(#"{\rtf1\ansi\b Bold}"#.utf8), forType: .rtf)
        selection.setString("    fallback\n", forType: .string)
        XCTAssertEqual(ClipboardService.markdown(from: selection), "**Bold**")
        selection.setData(Data(), forType: .rtf)
        XCTAssertEqual(ClipboardService.markdown(from: selection), "    fallback\n")
    }

    func testEmptySelectionPreservesTheClipboard() {
        let selection = pasteboard(), clipboard = pasteboard()
        selection.setString(" \n", forType: .string)
        clipboard.setString("previous", forType: .string)
        XCTAssertNotNil(ClipboardService.convertToMarkdown(from: selection, to: clipboard))
        XCTAssertNotNil(ClipboardService.copyAsRichText(from: selection, to: clipboard))
        XCTAssertEqual(clipboard.string(forType: .string), "previous")
    }
}
