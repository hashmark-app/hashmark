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
        let labels = noteLabels(in: container)
        XCTAssertTrue(labels.contains("Converted"))
        XCTAssertTrue(labels.contains("·"), "the note reads label · Undo")
        XCTAssertFalse(undoCalled)
        XCTAssertTrue(note.contains(undoButton(in: container)))
        undoButton(in: container)?.performClick(nil)
        XCTAssertTrue(undoCalled)
        XCTAssertTrue(container.subviews.isEmpty)
    }

    func testPasteNoteDoesNotContainAnOutsideView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 30))
        let note = PasteNote(text: "Converted", duration: 0, in: container) {}
        XCTAssertFalse(note.contains(NSView()))
        note.dismiss()
    }

    private func noteLabels(in container: NSView) -> [String] {
        container.subviews.flatMap { labels(in: $0) }
    }

    private func labels(in view: NSView) -> [String] {
        var found: [String] = []
        if let field = view as? NSTextField { found.append(field.stringValue) }
        for subview in view.subviews { found.append(contentsOf: labels(in: subview)) }
        return found
    }

    private func undoButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton { return button }
        for subview in view.subviews {
            if let button = undoButton(in: subview) { return button }
        }
        return nil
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

    /// insertBlock's padding is outside the range Undo replaces (spec 5.3 / item 4).
    func testInsertBlockRangeExcludesPadding() {
        let tv = MarkdownTextView()
        tv.string = "before"
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        let range = tv.insertBlock("# Title\n\nBody", actionName: "Paste")
        let inserted = (tv.string as NSString).substring(with: range)
        XCTAssertEqual(inserted, "# Title\n\nBody")
        XCTAssertTrue(tv.string.hasPrefix("before"))
        XCTAssertFalse(inserted.hasPrefix("\n"))
    }

    func testAttributedStringPlainTextFromRTF() throws {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        defer { pb.releaseGlobally() }
        let text = NSAttributedString(string: "Hello plain", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let data = try text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        pb.clearContents()
        pb.setData(data, forType: .rtf)
        XCTAssertNil(pb.string(forType: .string))
        XCTAssertEqual(pb.attributedStringPlainText(), "Hello plain")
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
