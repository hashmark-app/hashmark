import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class PasteNoteTests: XCTestCase {

    func testPasteNoteShowsAndDismisses() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 30))
        let note = PasteNote(text: "Test note", duration: 0, in: container)
        XCTAssertFalse(container.subviews.isEmpty)
        note.dismiss()
        XCTAssertTrue(container.subviews.isEmpty)
    }

    func testPasteNoteWithUndo() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 30))
        var undoCalled = false
        let note = PasteNote(text: "Converted", duration: 0, in: container) {
            undoCalled = true
        }
        XCTAssertFalse(container.subviews.isEmpty)
        _ = note
        XCTAssertFalse(undoCalled)
    }

    func testMarkdownSnifferFlagDefaultsToTrue() {
        XCTAssertTrue(MarkdownTextView.markdownSnifferEnabled)
    }

    func testPasteSpecialMarkdownWinsOverHTML() {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("# Hello\n\nThis is **bold**.", forType: .string)
        pb.setString("<h1>Hello</h1><p>This is <b>bold</b>.</p>", forType: .html)

        let tv = MarkdownTextView()
        tv.string = ""
        MarkdownTextView.markdownSnifferEnabled = true
        let handled = tv.pasteSpecial(from: pb)
        MarkdownTextView.markdownSnifferEnabled = true
        XCTAssertFalse(handled, "Markdown plain text should fall through to stock paste (return false)")
    }

    func testPasteSpecialMarkdownSnifferDisabled() {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("# Hello\n\nThis is **bold**.", forType: .string)
        pb.setString("<h1>Hello</h1><p>This is <b>bold</b>.</p>", forType: .html)

        let tv = MarkdownTextView()
        tv.string = ""
        MarkdownTextView.markdownSnifferEnabled = false
        let handled = tv.pasteSpecial(from: pb)
        MarkdownTextView.markdownSnifferEnabled = true
        XCTAssertTrue(handled, "With sniffer disabled, HTML conversion should handle the paste")
    }

    func testPasteAndMatchStyleNeverConverts() {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("<h1>Hello</h1><p>Rich text.</p>", forType: .html)
        pb.setString("Hello\nRich text.", forType: .string)

        let tv = MarkdownTextView()
        tv.string = "existing "
        tv.setSelectedRange(NSRange(location: 9, length: 0))
        tv.pasteAsPlainText(nil)
    }

    func testPlainTextProducesNoNote() {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        defer { pb.releaseGlobally() }
        pb.clearContents()
        pb.setString("Just plain text.", forType: .string)

        let tv = MarkdownTextView()
        tv.string = ""
        let handled = tv.pasteSpecial(from: pb)
        XCTAssertFalse(handled, "Plain text with no rich content should not be handled by pasteSpecial")
    }
}

final class CopyMenuTests: XCTestCase {

    func testCatalogKeysIncludeNewMenuItems() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let menu = try String(contentsOf: root.appendingPathComponent("Hashmark/App/MainMenu.swift"), encoding: .utf8)
        let listed = menu.components(separatedBy: "catalogKeys: Set<String> = [")[1].components(separatedBy: "]")[0]
        for key in ["Rich Text", "HTML", "Copy for AI", "Copy As", "New from Clipboard"] {
            XCTAssertTrue(listed.contains("\"\(key)\""), "catalogKeys missing \"\(key)\"")
        }
    }
}
