import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Clipboards shaped like what chat apps, Google Docs, Notion and Slack put on the pasteboard,
/// pasted into a real document window. The fixtures are hand-built to match the flavours those
/// apps are known to write (HTML next to a rendered or Markdown plain string), not captures
/// of the live apps. Results are written to the test host's temporary folder (paste-checks) for review.
final class PasteScenarioTests: XCTestCase {

    struct Clip { let name: String; let html: String?; let rtf: Data?; let plain: String? }

    static let chatGPTSelection = Clip(
        name: "chatgpt-selection",
        html: """
        <meta charset='utf-8'><h3 data-start="0" data-end="20">Setup steps</h3><ol data-start="22"><li data-start="22"><p data-start="25">Install the package:</p><pre class="overflow-visible!"><div class="contain-inline-size rounded-2xl"><div class="flex items-center">bash</div><div class="overflow-y-auto p-4" dir="ltr"><code class="whitespace-pre! language-bash">npm install hashmark\n</code></div></div></pre></li><li data-start="60"><p data-start="63">Run <code>hashmark --help</code> to confirm.</p></li></ol>
        """,
        rtf: nil,
        plain: "Setup steps\n\nInstall the package:\n\nbash\nnpm install hashmark\n\nRun hashmark --help to confirm.")

    static let chatGPTCopyButton = Clip(
        name: "chatgpt-copy-button",
        html: nil, rtf: nil,
        plain: "### Setup steps\n\n1. Install the package:\n\n   ```bash\n   npm install hashmark\n   ```\n\n2. Run `hashmark --help` to confirm.\n")

    static let claudeSelection = Clip(
        name: "claude-selection",
        html: """
        <meta charset='utf-8'><h2 class="text-xl font-bold">Comparison</h2><p class="whitespace-normal break-words">Two options:</p><table class="min-w-full"><thead><tr><th>Option</th><th>Cost</th></tr></thead><tbody><tr><td>A</td><td>$10</td></tr><tr><td>B</td><td>$20</td></tr></tbody></table><blockquote><p>Pick <strong>A</strong> for now.</p></blockquote>
        """,
        rtf: nil,
        plain: "Comparison\nTwo options:\nOption\tCost\nA\t$10\nB\t$20\nPick A for now.")

    static let googleDocs = Clip(
        name: "google-docs",
        html: """
        <meta charset='utf-8'><meta charset="utf-8"><b style="font-weight:normal;" id="docs-internal-guid-1a2b3c"><h1 dir="ltr" style="line-height:1.38;margin-top:20pt;margin-bottom:6pt;"><span style="font-size:20pt;font-family:Arial,sans-serif;font-weight:400;">Project Plan</span></h1><p dir="ltr" style="line-height:1.38;margin-top:0pt;margin-bottom:0pt;"><span style="font-size:11pt;font-family:Arial,sans-serif;font-weight:700;">Goal:</span><span style="font-size:11pt;font-family:Arial,sans-serif;"> ship in Q1.</span></p><ul style="margin-top:0;margin-bottom:0;padding-inline-start:48px;"><li dir="ltr" style="list-style-type:disc;font-size:11pt;"><p dir="ltr" role="presentation"><span>Design review</span></p></li><li dir="ltr" style="list-style-type:disc;font-size:11pt;"><p dir="ltr" role="presentation"><span>Build</span></p></li></ul></b>
        """,
        rtf: nil,
        plain: "Project Plan\nGoal: ship in Q1.\nDesign review\nBuild")

    static let notion = Clip(
        name: "notion",
        html: """
        <meta charset='utf-8'><h2>Meeting notes</h2><ul><li>Decide on launch date</li><li>Assign owners</li></ul><p>Next step: <a href="https://example.com/plan">the plan</a></p>
        """,
        rtf: nil,
        plain: "## Meeting notes\n\n- Decide on launch date\n- Assign owners\n\nNext step: [the plan](https://example.com/plan)")

    static let slack = Clip(
        name: "slack",
        html: """
        <meta charset='utf-8'><b data-stringify-type="bold" style="box-sizing:inherit;font-weight:700;">Release notes</b><br aria-hidden="true"><span class="c-mrkdwn__br" data-stringify-type="paragraph-break"></span>1. <span data-stringify-type="code" style="font-family:Monaco,Menlo,Consolas,monospace;">v1.2</span> is out<br>2. <i data-stringify-type="italic">Thanks</i> everyone
        """,
        rtf: nil,
        plain: "Release notes\n\n1. v1.2 is out\n2. Thanks everyone")

    static let wordRTF: Clip = {
        let s = NSMutableAttributedString(string: "Agenda\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 24)])
        s.append(NSAttributedString(string: "Review the budget and the plan.\n", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        let data = try? s.data(from: NSRange(location: 0, length: s.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        return Clip(name: "word-rtf", html: nil, rtf: data, plain: "Agenda\nReview the budget and the plan.\n")
    }()

    static let codeEditor = Clip(
        name: "code-editor",
        html: "<meta charset='utf-8'><div style=\"color:#d4d4d4;background-color:#1e1e1e;font-family:Menlo\"><div><span style=\"color:#569cd6;\">let</span> x = 1</div></div>",
        rtf: nil, plain: "let x = 1")

    private func board(_ clip: Clip) -> NSPasteboard {
        let pb = NSPasteboard(name: .init(UUID().uuidString))
        addTeardownBlock { pb.releaseGlobally() }
        pb.clearContents()
        if let html = clip.html { pb.setString(html, forType: .html) }
        if let rtf = clip.rtf { pb.setData(rtf, forType: .rtf) }
        if let plain = clip.plain { pb.setString(plain, forType: .string) }
        return pb
    }

    private func open(_ text: String = "Start\n\n") throws -> (MarkdownDocument, DocumentWindowController) {
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("Paste.md")
        try Data(text.utf8).write(to: url)
        let previous = ViewMode.stored
        ViewMode.stored = .split
        defer { ViewMode.stored = previous }
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock {
            document.updateChangeCount(.changeCleared)
            document.close()
        }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))
        controller.textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return (document, controller)
    }

    /// The test host is sandboxed, so results go to its temporary folder; the orchestrator copies them out.
    static var outputDirectory: URL { FileManager.default.temporaryDirectory.appendingPathComponent("paste-checks") }

    private func record(_ name: String, _ text: String) {
        let dir = Self.outputDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? text.write(to: dir.appendingPathComponent("paste-\(name).md"), atomically: true, encoding: .utf8)
    }

    private func snapshot(_ controller: DocumentWindowController, _ name: String) {
        guard let content = controller.window?.contentView else { return }
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: rep)
        let editor = controller.textView
        if let scroll = editor.enclosingScrollView, let editorRep = editor.bitmapImageRepForCachingDisplay(in: editor.visibleRect) {
            editor.cacheDisplay(in: editor.visibleRect, to: editorRep)
            let frame = scroll.contentView.convert(scroll.contentView.bounds, to: content)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            editorRep.draw(in: NSRect(x: frame.minX, y: frame.minY, width: editor.visibleRect.width, height: editor.visibleRect.height))
            NSGraphicsContext.restoreGraphicsState()
        }
        let dir = Self.outputDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("\(name).png"))
    }

    // MARK: Scenarios

    func testChatGPTSelectionConvertsWithFencedCodeInTheList() throws {
        let (_, c) = try open()
        XCTAssertTrue(c.textView.pasteSpecial(from: board(Self.chatGPTSelection)))
        let text = c.textView.string
        record("chatgpt-selection", text)
        XCTAssertTrue(text.contains("### Setup steps"), text)
        XCTAssertTrue(text.contains("1. Install the package:"), text)
        XCTAssertTrue(text.contains("```bash") || text.contains("```"), "the fence survives inside the list item:\n\(text)")
        XCTAssertTrue(text.contains("npm install hashmark"), text)
        XCTAssertTrue(text.contains("`hashmark --help`"), text)
        XCTAssertNotNil(c.pasteNote, "converted paste shows the note")
        snapshot(c, "paste-chatgpt-selection-note")
    }

    func testMarkdownPlainTextWinsAndShowsNoNote() throws {
        let (_, c) = try open()
        XCTAssertTrue(c.textView.pasteSpecial(from: board(Self.chatGPTCopyButton)) == false, "plain Markdown falls through to the stock paste")
        XCTAssertNil(c.pasteNote)
    }

    func testClaudeSelectionTableAndQuote() throws {
        let (_, c) = try open()
        XCTAssertTrue(c.textView.pasteSpecial(from: board(Self.claudeSelection)))
        let text = c.textView.string
        record("claude-selection", text)
        XCTAssertTrue(text.contains("## Comparison"), text)
        XCTAssertTrue(text.contains("| Option | Cost |"), text)
        XCTAssertTrue(text.contains("> Pick **A** for now."), text)
        XCTAssertNotNil(c.pasteNote)
    }

    func testGoogleDocsHTMLConverts() throws {
        let (_, c) = try open()
        XCTAssertTrue(c.textView.pasteSpecial(from: board(Self.googleDocs)))
        let text = c.textView.string
        record("google-docs", text)
        XCTAssertTrue(text.contains("# Project Plan"), text)
        XCTAssertTrue(text.contains("**Goal:**"), text)
        XCTAssertTrue(text.contains("- Design review"), text)
        XCTAssertFalse(text.contains("docs-internal-guid"))
        XCTAssertNotNil(c.pasteNote)
    }

    func testNotionMarkdownPlainWins() throws {
        let (_, c) = try open()
        XCTAssertFalse(c.textView.pasteSpecial(from: board(Self.notion)), "Notion's plain text is Markdown, so it pastes as is")
        XCTAssertNil(c.pasteNote)
    }

    func testSlackHTML() throws {
        let (_, c) = try open()
        let handled = c.textView.pasteSpecial(from: board(Self.slack))
        record("slack", c.textView.string + "\n(handled=\(handled))")
        // Slack's HTML has no block structure HTMLToMarkdown treats as rich except bold/italic/code.
        XCTAssertTrue(handled)
        let text = c.textView.string
        XCTAssertTrue(text.contains("**Release notes**"), text)
        // Soft line breaks are two-space breaks, never a visible backslash.
        XCTAssertFalse(text.contains("\\"), text)
        XCTAssertTrue(text.contains("v1.2 is out  \n2."), text)
    }

    func testWordRTFConverts() throws {
        let (_, c) = try open()
        let handled = c.textView.pasteSpecial(from: board(Self.wordRTF))
        record("word-rtf", c.textView.string + "\n(handled=\(handled))")
        XCTAssertTrue(handled)
        XCTAssertTrue(c.textView.string.contains("# Agenda"), c.textView.string)
    }

    func testCodeEditorHTMLStaysPlain() throws {
        let (_, c) = try open()
        XCTAssertFalse(c.textView.pasteSpecial(from: board(Self.codeEditor)))
        XCTAssertNil(c.pasteNote)
    }

    // MARK: The note

    func testNoteUndoRestoresPlainTextAsOneStepAndCommandZStillWorks() throws {
        let (doc, c) = try open()
        let before = c.textView.string
        asEvent(doc) { _ = c.textView.pasteSpecial(from: board(Self.googleDocs)) }
        let converted = c.textView.string
        XCTAssertNotEqual(converted, before)
        let button = try XCTUnwrap(c.pasteNote?.undoButton)
        asEvent(doc) { button.performClick(nil) }
        XCTAssertTrue(c.textView.string.contains("Project Plan\nGoal: ship in Q1."), c.textView.string)
        XCTAssertFalse(c.textView.string.contains("# Project Plan"))
        XCTAssertNil(c.pasteNote, "the note goes away after Undo")
        spin(for: 0.3)
        XCTAssertTrue(doc.isDocumentEdited)
        // One ⌘Z reverts the plain-text replacement; a second removes the paste.
        doc.undoManager?.undo()
        XCTAssertEqual(c.textView.string, converted)
        doc.undoManager?.undo()
        XCTAssertEqual(c.textView.string, before)
    }

    func testNoteClearsOnSelectionChange() throws {
        let (_, c) = try open()
        _ = c.textView.pasteSpecial(from: board(Self.googleDocs))
        XCTAssertNotNil(c.pasteNote)
        c.textView.setSelectedRange(NSRange(location: 0, length: 0))
        spin(for: 0.2)
        XCTAssertNil(c.pasteNote)
    }

    func testNoteClearsOnTyping() throws {
        let (_, c) = try open()
        _ = c.textView.pasteSpecial(from: board(Self.googleDocs))
        XCTAssertNotNil(c.pasteNote)
        c.textView.insertText("x", replacementRange: c.textView.selectedRange())
        spin(for: 0.2)
        XCTAssertNil(c.pasteNote)
    }

    func testNoteClearsOnClickElsewhereButNotOnItself() throws {
        let (_, c) = try open()
        _ = c.textView.pasteSpecial(from: board(Self.googleDocs))
        let button = try XCTUnwrap(c.pasteNote?.undoButton)
        c.dismissPasteNoteOnClick(in: button)
        XCTAssertNotNil(c.pasteNote, "a click on the note's own button keeps it")
        c.dismissPasteNoteOnClick(in: c.textView)
        XCTAssertNil(c.pasteNote)
    }

    func testPasteAndMatchStyleNeverConverts() throws {
        let (_, c) = try open()
        let pb = board(Self.googleDocs)
        let saved = NSPasteboard.general.string(forType: .string)
        defer { if let saved { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(saved, forType: .string) } }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pb.string(forType: .string) ?? "", forType: .string)
        c.textView.pasteAsPlainText(nil)
        XCTAssertTrue(c.textView.string.contains("Project Plan"))
        XCTAssertNil(c.pasteNote)
    }
}
