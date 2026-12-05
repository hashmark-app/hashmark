import AppKit
import WebKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Real document windows: table editing through the preview bridge, outline navigation,
/// Live mode, and snapshots of what the window shows (written to $HASHMARK_SNAPSHOTS).
final class WindowIntegrationTests: XCTestCase {

    static let sample = """
    # Guide

    Intro with **bold**, `code`, "quotes" -- and $e^{i\\pi}+1=0$ :rocket:.

    ## Tasks

    - [ ] first task
    - [x] second task

    ## Table

    | Fruit | Qty |
    | ----- | --- |
    | Apple | 3   |
    | Pear  | 5   |

    > [!TIP]
    > Alerts render like GitHub.

    ```swift
    let answer = 42 // highlighted
    ```

    $$
    \\int_0^1 x^2\\,dx = \\frac{1}{3}
    $$

    ```mermaid
    graph LR
      A[Write] --> B[Preview]
    ```

    ## Last section

    The end.

    """

    private func open(_ text: String = sample, mode: ViewMode = .split) throws -> (MarkdownDocument, DocumentWindowController) {
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("Guide.md")
        try Data(text.utf8).write(to: url)
        let previous = ViewMode.stored
        ViewMode.stored = mode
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
        return (document, controller)
    }

    private func bridge(_ controller: DocumentWindowController, _ script: String) -> Any? {
        var result: Result<Any, Error>?
        controller.preview.evaluateInBridgeWorld(script) { result = $0 }
        spin(until: { result != nil })
        if case .failure(let error) = result { XCTFail("JS: \(error)") }
        return try? result?.get()
    }

    /// Diagrams still draw when a window opens with them (their web view now comes after the
    /// window's first frame). That a document without diagrams never creates it is checked in
    /// cold launches (trace mark "mermaid web view created"), since tests share one process.
    func testDiagramsDrawAfterTheFirstFrame() throws {
        let (_, controller) = try open()
        XCTAssertTrue(spin(until: { controller.lastRendered?.html.contains("mdr-diagram-pending") == false
            || controller.preview.hasShownContent && MermaidRenderer.shared.hasWebView }, timeout: 30))
        XCTAssertTrue(MermaidRenderer.shared.hasWebView, "the sample's diagram is drawn")
    }

    /// The key-view loop is worked out when keyboard navigation first needs it: moving focus
    /// with Control-Tab still goes from the editor to the next view, as with AppKit's own loop.
    func testKeyViewLoopIsWorkedOutWhenNeeded() throws {
        let (_, controller) = try open()
        let window = try XCTUnwrap(controller.window as? DocumentWindow)
        window.recalculateKeyViewLoop() // what AppKit does as a window joins a tab group
        XCTAssertTrue(window.keyViewLoopIsStaleForTesting, "not computed on request")
        XCTAssertTrue(window.makeFirstResponder(controller.textView))
        window.selectKeyView(following: controller.textView)
        XCTAssertFalse(window.keyViewLoopIsStaleForTesting, "computed when navigation needed it")
        let moved = try XCTUnwrap(window.firstResponder as? NSView)
        XCTAssertFalse(moved === controller.textView, "focus moved on from the editor")
        // The same order AppKit's own recalculation gives.
        let expected = controller.textView.nextValidKeyView
        window.recalculateKeyViewLoop()
        window.updateKeyViewLoopIfNeeded()
        XCTAssertTrue(controller.textView.nextValidKeyView === expected)
    }

    // MARK: Find and Replace from the find bar (regression tests for 2409014)

    /// Sends an Edit ▸ Find menu item (tag = the action) as the menu would: to the first object in
    /// the window's responder chain that handles it, if that object enables it. (Walked by hand:
    /// under the test runner the app isn't active, so no window is key.)
    private func findMenu(_ action: NSTextFinder.Action, in window: NSWindow) -> Bool {
        let item = NSMenuItem(title: "Find", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        item.tag = action.rawValue
        var responder: NSResponder? = window.firstResponder
        while let r = responder, !r.responds(to: item.action) { responder = r.nextResponder }
        guard let target = responder else { return false }
        if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { return false }
        return target.tryToPerform(item.action!, with: item)
    }

    private func editableFields(in view: NSView) -> [NSTextField] {
        var fields: [NSTextField] = []
        if let field = view as? NSTextField, field.isEditable { fields.append(field) }
        for sub in view.subviews { fields += editableFields(in: sub) }
        return fields
    }

    /// Types `text` into a find bar field as a user would (focus it, replace its contents).
    private func type(_ text: String, into field: NSTextField, in window: NSWindow) {
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        field.currentEditor()?.insertText(text)
    }

    /// Return in a field: the field editor's insertNewline, as a key press does. (Sending the
    /// field's action instead doesn't search, even in a plain AppKit text view.)
    private func pressReturn(in field: NSTextField) {
        field.currentEditor()?.insertNewline(nil)
    }

    /// A document long enough that the word is far from the start, opened in split view and
    /// fully loaded (preview whole, editor styled), with the editor focused.
    private func openLongDocument(lastWord: String) throws -> (DocumentWindowController, NSWindow) {
        var text = Self.sample
        for i in 1...600 { text += "Paragraph \(i) with some filler text to make the document long.\n\n" }
        text += "Near the end is \(lastWord) and then the end.\n"
        let (_, controller) = try open(text, mode: .split)
        XCTAssertTrue(spin(until: { controller.hasShownRender }, timeout: 30))
        spin(for: 1.0) // the whole document in, styling and setup after the first frame done
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.makeFirstResponder(controller.textView))
        return (controller, window)
    }

    /// Edit ▸ Find in the editor, type a word, Find Next with Return in the find field: the word
    /// is selected in the editor.
    func testEditorFindNextWithReturnSelectsTheWord() throws {
        let (controller, window) = try openLongDocument(lastWord: "QUOKKAEND")
        XCTAssertTrue(findMenu(.showFindInterface, in: window), "Edit ▸ Find reaches the editor")
        let bar = try XCTUnwrap(controller.textView.enclosingScrollView?.findBarView, "no find bar in the editor")
        let field = try XCTUnwrap(editableFields(in: bar).first)
        type("QUOKKAEND", into: field, in: window)
        pressReturn(in: field)
        let expected = (controller.textView.string as NSString).range(of: "QUOKKAEND")
        XCTAssertTrue(spin(until: { NSEqualRanges(controller.textView.selectedRange(), expected) }, timeout: 5),
                      "selected \(NSStringFromRange(controller.textView.selectedRange())), expected \(NSStringFromRange(expected))")
    }

    /// The same with Edit ▸ Find ▸ Find Next (⌘G) while the find field has focus: the menu item
    /// travels up the responder chain from the field, which isn't inside the text view.
    func testEditorFindNextFromMenuWhileFindFieldHasFocusSelectsTheWord() throws {
        let (controller, window) = try openLongDocument(lastWord: "WOMBATEND")
        XCTAssertTrue(findMenu(.showFindInterface, in: window))
        let bar = try XCTUnwrap(controller.textView.enclosingScrollView?.findBarView)
        let field = try XCTUnwrap(editableFields(in: bar).first)
        type("WOMBATEND", into: field, in: window)
        XCTAssertTrue(findMenu(.nextMatch, in: window), "Find Next reaches something with the find field focused")
        let expected = (controller.textView.string as NSString).range(of: "WOMBATEND")
        XCTAssertTrue(spin(until: { NSEqualRanges(controller.textView.selectedRange(), expected) }, timeout: 5),
                      "selected \(NSStringFromRange(controller.textView.selectedRange())), expected \(NSStringFromRange(expected))")
    }

    /// Edit ▸ Find and Replace in the editor: Replace All with the replace bar replaces the word
    /// in the editor's text (and so in the document).
    func testEditorReplaceAllFromTheReplaceBar() throws {
        let (controller, window) = try openLongDocument(lastWord: "KOALAEND")
        XCTAssertTrue(findMenu(.showReplaceInterface, in: window), "Edit ▸ Find and Replace reaches the editor")
        let bar = try XCTUnwrap(controller.textView.enclosingScrollView?.findBarView)
        let fields = editableFields(in: bar)
        XCTAssertGreaterThanOrEqual(fields.count, 2, "find and replace fields")
        guard fields.count >= 2 else { return }
        type("KOALAEND", into: fields[0], in: window)
        type("PLATYPUS", into: fields[1], in: window)
        XCTAssertTrue(findMenu(.replaceAll, in: window), "Replace All reaches the editor")
        XCTAssertTrue(spin(until: { controller.textView.string.contains("is PLATYPUS and") }, timeout: 5), "replaced")
        XCTAssertFalse(controller.textView.string.contains("KOALAEND"))
    }

    /// Preview Find with Return in the preview's find field (split view, preview focused).
    func testPreviewFindNextWithReturnSelectsTheWord() throws {
        let (controller, window) = try openLongDocument(lastWord: "EMUEND")
        XCTAssertTrue(window.makeFirstResponder(controller.preview.webView))
        XCTAssertTrue(findMenu(.showFindInterface, in: window), "Edit ▸ Find reaches the preview")
        let bar = try XCTUnwrap(controller.previewFindBarForTesting, "no find bar over the preview")
        let field = try XCTUnwrap(editableFields(in: bar).first)
        type("EMUEND", into: field, in: window)
        pressReturn(in: field)
        XCTAssertTrue(spin(until: {
            (self.bridge(controller, "return String(window.getSelection())") as? String) == "EMUEND"
        }, timeout: 10), "the word is selected in the preview")
    }

    /// Edit ▸ Find with only the preview showing: Cmd-F opens the find bar over the preview,
    /// and Find Next selects (and so highlights) the match, including the document's last word.
    func testFindInPreviewOnlyMode() throws {
        try findInPreviewOnlyMode()
    }

    /// The same with the plain (not incremental) find bar of macOS 27.0 and 27.1, on any macOS.
    /// The first Find Next used to leave the match just below the bottom edge now and then: the
    /// page was laid out below the find bar only after WebKit had revealed the match.
    func testFindInPreviewOnlyModeWithThePlainFindBar() throws {
        FindBarSupport.plainForTesting = true
        defer { FindBarSupport.plainForTesting = false }
        try findInPreviewOnlyMode()
    }

    private func findInPreviewOnlyMode() throws {
        var text = Self.sample
        for i in 1...400 { text += "Paragraph \(i) with some filler text to make the page long.\n\n" }
        text += "The very last word is ZEBRAFINAL\n"
        let (_, controller) = try open(text, mode: .preview)
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.makeFirstResponder(controller.preview.webView))

        func menuAction(_ action: NSTextFinder.Action) -> Bool {
            let item = NSMenuItem(title: "Find", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
            item.tag = action.rawValue
            // The menu item goes to the first object in the focused window's responder chain
            // that handles it, which must also enable it. (Walked by hand: under the test
            // runner the app isn't active, so no window is key.)
            var responder: NSResponder? = window.firstResponder
            while let r = responder, !r.responds(to: item.action) { responder = r.nextResponder }
            guard let target = responder else { return false }
            if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { return false }
            return target.tryToPerform(item.action!, with: item)
        }
        XCTAssertTrue(menuAction(.showFindInterface), "Edit ▸ Find reaches nothing with the preview focused")
        let bar = try XCTUnwrap(controller.previewFindBarForTesting, "no find bar over the preview")
        XCTAssertGreaterThan(bar.frame.height, 0)
        XCTAssertLessThan(controller.preview.webView.frame.maxY, window.contentView!.bounds.height + 1)
        // Laid out at once, not at the next display pass: the page is below the bar before any
        // match is selected and scrolled to.
        XCTAssertEqual(bar.frame.minY, bar.superview!.safeAreaInsets.top, accuracy: 0.5, "the bar is below the toolbar")
        XCTAssertEqual(controller.preview.webView.frame.minY, bar.frame.maxY, accuracy: 0.5, "the page is below the bar")

        func editableField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let f = editableField(in: sub) { return f } }
            return nil
        }
        let field = try XCTUnwrap(editableField(in: bar))
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        field.currentEditor()?.insertText("ZEBRAFINAL")
        XCTAssertTrue(menuAction(.nextMatch))
        let selected = spin(until: {
            (self.bridge(controller, "return String(window.getSelection())") as? String) == "ZEBRAFINAL"
        }, timeout: 10)
        XCTAssertTrue(selected, "the last word is not selected in the preview")
        // The match is scrolled into view (the page scrolls a moment after the selection shows).
        let visible = spin(until: {
            (self.bridge(controller, """
                const r = window.getSelection().getRangeAt(0).getBoundingClientRect();
                return r.top >= 0 && r.bottom <= window.innerHeight;
                """) as? Bool) == true
        }, timeout: 5)
        XCTAssertTrue(visible, "the match is scrolled into view")
        // Leaving preview-only mode hides the preview's find bar with the preview.
        controller.apply(.editor)
        XCTAssertNil(controller.previewFindBarForTesting)
    }

    /// A cell being edited stays in edit mode, with its text, through a re-render: no moment
    /// without it (that gap made testEditTableCellThroughPreview flaky, and dropped keys typed
    /// into the cell meanwhile).
    func testCellEditSurvivesARerenderWithoutAGap() throws {
        let (_, controller) = try open()
        _ = bridge(controller, """
            const cell = [...document.querySelectorAll('td')].find(td => td.textContent.trim() === 'Apple');
            cell.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
            return 1;
            """)
        XCTAssertTrue(spin(until: {
            (self.bridge(controller, "const c = document.querySelector('.mdr-editing'); return c ? c.textContent : '';") as? String) == "Apple"
        }), "cell entered edit mode")
        // Re-render with the page as the app would send it (no edit state in it), then look in
        // the same turn.
        let during = bridge(controller, """
            document.querySelector('.mdr-editing').textContent = 'Apricot';
            const page = document.getElementById('mdr-content').cloneNode(true);
            for (const c of page.querySelectorAll('.mdr-editing')) { c.classList.remove('mdr-editing'); c.removeAttribute('contenteditable'); }
            window.__mdr.update(page.innerHTML);
            const c = document.querySelector('.mdr-editing');
            return c ? c.textContent + '|' + c.getAttribute('contenteditable') : 'none';
            """) as? String
        XCTAssertEqual(during, "Apricot|plaintext-only", "still editing, with its text, right after the re-render")
    }

    func testEditTableCellThroughPreview() throws {
        let (_, controller) = try open()
        // Click the "Apple" cell: it becomes editable and shows its markdown source.
        _ = bridge(controller, """
            const cell = [...document.querySelectorAll('td')].find(td => td.textContent.trim() === 'Apple');
            cell.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
            return 1;
            """)
        XCTAssertTrue(spin(until: {
            (self.bridge(controller, "const c = document.querySelector('.mdr-editing'); return c ? c.textContent : '';") as? String) == "Apple"
        }), "cell entered edit mode")
        // Type a new value and press Tab.
        _ = bridge(controller, """
            const c = document.querySelector('.mdr-editing');
            c.textContent = 'Banana';
            c.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true }));
            return 1;
            """)
        XCTAssertTrue(spin(until: { controller.textView.string.contains("| Banana | 3   |") }), controller.textView.string)
        XCTAssertTrue(controller.textView.string.contains("| Fruit  | Qty |"), "columns re-aligned")
        // Tab moved editing to the next cell (Qty of the same row), even across the re-render.
        XCTAssertTrue(spin(until: {
            (self.bridge(controller, "const c = document.querySelector('.mdr-editing'); return c ? c.textContent : '';") as? String) == "3"
        }), "next cell is being edited")
        // Escape cancels without changing anything.
        _ = bridge(controller, """
            const c = document.querySelector('.mdr-editing');
            c.textContent = 'zzz';
            c.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true }));
            return 1;
            """)
        spin(for: 0.3)
        XCTAssertFalse(controller.textView.string.contains("zzz"))
        // Tab on the last cell adds a row.
        _ = bridge(controller, """
            const cells = document.querySelectorAll('table td');
            cells[cells.length - 1].dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
            return 1;
            """)
        XCTAssertTrue(spin(until: { (self.bridge(controller, "return !!document.querySelector('.mdr-editing');") as? Bool) == true }))
        _ = bridge(controller, """
            document.querySelector('.mdr-editing').dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true }));
            return 1;
            """)
        XCTAssertTrue(spin(until: { TableEditor.table(atLine: 12, in: controller.textView.string)?.rows.count == 4 }), controller.textView.string)
        // Undo restores the source.
        controller.markdownDocument?.undoManager?.undo()
        controller.markdownDocument?.undoManager?.undo()
        XCTAssertTrue(spin(until: { controller.textView.string.contains("| Apple | 3   |") }), controller.textView.string)
    }

    func testOutlineNavigationAndSectionMove() throws {
        let (_, controller) = try open(mode: .editor)
        XCTAssertTrue(spin(until: { controller.sidebar.headings.count == 4 }))
        XCTAssertEqual(controller.sidebar.headings.map(\.title), ["Guide", "Tasks", "Table", "Last section"])
        let last = try XCTUnwrap(controller.sidebar.headings.last)
        controller.reveal(line: last.line)
        XCTAssertEqual((controller.textView.string as NSString).substring(with: NSRange(location: controller.textView.selectedRange().location, length: 15)), "## Last section")
        // Drag "Last section" above "Tasks".
        let tasks = controller.sidebar.headings[1]
        controller.moveSection(last, before: tasks)
        XCTAssertTrue(controller.textView.string.contains("Intro with"))
        XCTAssertEqual(MarkdownRenderer.render(controller.textView.string).headings.map(\.title),
                       ["Guide", "Last section", "Tasks", "Table"])
        XCTAssertEqual(controller.textView.string.count, Self.sample.count, "nothing lost or duplicated")
    }

    func testLiveModeKeepsTextAndHidesSyntax() throws {
        let (_, controller) = try open(mode: .live)
        XCTAssertEqual(controller.textView.string, Self.sample)
        let storage = try XCTUnwrap(controller.textView.textStorage)
        // The caret starts on line 1, so its '#' is shown (dimmed) for editing; moving away hides it.
        XCTAssertNil(storage.attribute(.mdrHidden, at: 0, effectiveRange: nil))
        controller.textView.setSelectedRange(NSRange(location: (Self.sample as NSString).range(of: "The end.").location, length: 0))
        XCTAssertNotNil(storage.attribute(.mdrHidden, at: 0, effectiveRange: nil))
        let checkbox = (Self.sample as NSString).range(of: "- [ ] first").location
        XCTAssertNotNil(storage.attribute(.mdrDecoration, at: checkbox, effectiveRange: nil))
        // Leaving Live mode restores the plain source editor.
        controller.apply(.editor)
        XCTAssertNil(storage.attribute(.mdrHidden, at: 0, effectiveRange: nil))
    }

    /// The toolbar's segments are icons only. Each speaks its image's accessibility
    /// description, and draws no text beside the icon.
    func testToolbarSegmentsHaveVoiceOverLabels() throws {
        let (_, controller) = try open(mode: .editor)
        let toolbar = try XCTUnwrap(controller.window?.toolbar)
        let viewMode = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "viewMode" }?.view as? NSSegmentedControl)
        let formatting = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "formatting" }?.view as? NSSegmentedControl)
        func spoken(_ control: NSSegmentedControl) -> [String] {
            (control.accessibilityChildren() ?? []).flatMap { group in
                ((group as AnyObject).accessibilityChildren?() ?? []) ?? []
            }.compactMap { ($0 as AnyObject).accessibilityLabel?() ?? nil }
        }
        XCTAssertEqual(spoken(viewMode), ["Editor", "Split", "Preview", "Live"])
        XCTAssertEqual(spoken(formatting), ["Bold", "Italic", "Code", "Link", "Task"])
        for control in [viewMode, formatting] {
            for index in 0..<control.segmentCount {
                XCTAssertTrue(control.label(forSegment: index)?.isEmpty ?? true, "segment \(index) shows only its icon")
            }
        }
        controller.showOutline(nil)
        let list = try XCTUnwrap(controller.window.flatMap { Self.view(in: $0.contentView, identifier: "sidebarList") as? NSOutlineView })
        // A label of "Outline" duplicates the list role. VoiceOver needs a different name.
        XCTAssertEqual(list.accessibilityLabel(), "Headings")
        controller.showFiles(nil)
        XCTAssertEqual(list.accessibilityLabel(), "Files")
    }

    private static func view(in root: NSView?, identifier: String) -> NSView? {
        guard let root else { return nil }
        if root.accessibilityIdentifier() == identifier { return root }
        for child in root.subviews {
            if let found = view(in: child, identifier: identifier) { return found }
        }
        return nil
    }

    // MARK: Snapshots

    /// Writes PNGs of the window in each mode to $HASHMARK_SNAPSHOTS (for visual review).
    func testWindowSnapshots() throws {
        guard let output = ProcessInfo.processInfo.environment["HASHMARK_SNAPSHOTS"] else { throw XCTSkip("set HASHMARK_SNAPSHOTS") }
        let dir = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (_, controller) = try open(mode: .split)
        controller.window?.setContentSize(NSSize(width: 1300, height: 860))
        controller.showOutline(nil)
        XCTAssertTrue(spin(until: { !(controller.lastRendered?.pendingDiagrams.isEmpty == false) && controller.lastRendered?.html.contains("mdr-diagram-light") == true }, timeout: 30))
        spin(for: 1.0)
        try snapshot(controller, to: dir.appendingPathComponent("split.png"))
        controller.apply(.live)
        controller.textView.setSelectedRange(NSRange(location: (Self.sample as NSString).range(of: "Intro").location + 3, length: 0))
        spin(for: 0.5)
        try snapshot(controller, to: dir.appendingPathComponent("live.png"))
        let focusWasOn = AppSettings.focusMode
        defer { AppSettings.focusMode = focusWasOn }
        AppSettings.focusMode = true
        spin(for: 0.3)
        try snapshot(controller, to: dir.appendingPathComponent("live-focus.png"))
        AppSettings.focusMode = false
        controller.apply(.preview)
        spin(for: 1.0)
        try snapshot(controller, to: dir.appendingPathComponent("preview.png"))

        // Folder sidebar: Files tab searching the text of every markdown file in the folder.
        let folder = try XCTUnwrap(controller.documentDirectoryURL)
        try "# Release notes\n\nThe needle is here.\n".write(to: folder.appendingPathComponent("Notes.md"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try "Another needle in docs.\n".write(to: folder.appendingPathComponent("docs/Setup.md"), atomically: true, encoding: .utf8)
        controller.apply(.split)
        controller.showFiles(nil)
        controller.sidebar.setSearchText("needle")
        XCTAssertTrue(spin(until: { controller.sidebar.searchResultCount >= 2 }, timeout: 10), "\(controller.sidebar.searchResultCount)")
        spin(for: 0.3)
        try snapshot(controller, to: dir.appendingPathComponent("folder-search.png"))
        controller.sidebar.setSearchText("")
        controller.showOutline(nil)

        // Quick Look: the exact HTML the extension returns, rendered by WebKit (offscreen).
        let (html, _) = QuickLookHTML.build(markdown: Self.sample, title: "Guide.md", directory: folder)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 860, height: 1100), configuration: config)
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web
        web.loadHTMLString(html, baseURL: nil)
        XCTAssertTrue(spin(until: { !web.isLoading }, timeout: 10))
        spin(for: 0.5)
        var image: NSImage?
        web.takeSnapshot(with: nil) { snapshot, _ in image = snapshot }
        XCTAssertTrue(spin(until: { image != nil }))
        let rep = try XCTUnwrap(image.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation ?? Data()) })
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: dir.appendingPathComponent("quicklook-preview.png"))
        window.orderOut(nil)
    }

    /// The window's views, with the web view's content composited in (it doesn't draw through cacheDisplay).
    private func snapshot(_ controller: DocumentWindowController, to url: URL) throws {
        let content = try XCTUnwrap(controller.window?.contentView)
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        let rep = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: rep)
        // With the sidebar showing, the window is layer-backed (vibrancy) and cacheDisplay misses
        // the editor's layer; draw the editor's visible text into the snapshot directly.
        let editor = controller.textView
        if let scroll = editor.enclosingScrollView, !scroll.isHidden, scroll.window != nil, scroll.frame.width > 10,
           let editorRep = editor.bitmapImageRepForCachingDisplay(in: editor.visibleRect) {
            editor.cacheDisplay(in: editor.visibleRect, to: editorRep)
            let frame = scroll.contentView.convert(scroll.contentView.bounds, to: content)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            editorRep.draw(in: content.isFlipped ? NSRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame)
            NSGraphicsContext.restoreGraphicsState()
        }
        let webView = controller.preview.webView
        if !webView.isHidden, webView.window != nil, webView.frame.width > 10 {
            var image: NSImage?
            webView.takeSnapshot(with: nil) { snapshot, _ in image = snapshot }
            XCTAssertTrue(spin(until: { image != nil }))
            let frame = webView.convert(webView.bounds, to: content)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image?.draw(in: content.isFlipped ? NSRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame)
            NSGraphicsContext.restoreGraphicsState()
        }
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
    }
}

/// A document changed by another app (git, another editor) while open and unedited here.
final class ExternalChangeTests: XCTestCase {
    func testUneditedDocumentReloadsWhenChangedOnDisk() throws {
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("watched.md")
        try Data("# Before\n".utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock { document.close() }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))
        spin(for: 1.5) // file modification dates have 1 s resolution
        var coordinatorError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: [], error: &coordinatorError) { target in
            try? Data("# After\n\nChanged elsewhere.\n".utf8).write(to: target)
        }
        XCTAssertNil(coordinatorError)
        let reloaded = spin(until: { controller.textView.string.contains("Changed elsewhere") }, timeout: 15)
        XCTAssertTrue(reloaded, "editor still shows: \(controller.textView.string)")
        if reloaded {
            XCTAssertTrue(spin(until: { controller.lastRendered?.html.contains("Changed elsewhere") == true }, timeout: 10),
                          "preview re-rendered")
        }
    }
}
