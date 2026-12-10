import AppKit
import XCTest

/// Find and Replace with real key presses against the app (run with the HashmarkReleaseUITests
/// scheme to test the Release build): the system find bar in whichever pane has focus.
final class FindUITests: XCTestCase {
    private var app: XCUIApplication!
    private var folder: URL!

    /// Four matches for "needle" ignoring case: Ln 3 Col 7, Ln 5 Col 1, Ln 5 Col 14, Ln 7 Col 6.
    static let small = "# Find\n\nalpha needle beta\n\nNeedle gamma needles\n\nlast needle\n"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestSigning.requireSameTeam()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-find-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        app?.terminate()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    private func launch(_ markdown: String, mode: Int = 1, dark: Bool = false, trace: String? = nil) throws {
        let file = folder.appendingPathComponent("Find.md")
        try Data(markdown.utf8).write(to: file)
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_APPEARANCE"] = dark ? "dark" : "light"
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_OPEN_FILE"] = file.path
        app.launchEnvironment["MDR_VIEW_MODE"] = String(mode)
        app.launchEnvironment["MDR_SIDEBAR"] = "0"
        // HASHMARK_TRACE_DIR (TEST_RUNNER_HASHMARK_TRACE_DIR for xcodebuild): the app's
        // main-thread stall probe writes there.
        if let trace, let dir = ProcessInfo.processInfo.environment["HASHMARK_TRACE_DIR"] {
            app.launchEnvironment["HASHMARK_TRACE_OPEN"] = "1"
            app.launchEnvironment["HASHMARK_TRACE_FILE"] = dir + "/" + trace + ".txt"
            if let ms = ProcessInfo.processInfo.environment["HASHMARK_TRACE_STALL_MS"] { app.launchEnvironment["HASHMARK_TRACE_STALL_MS"] = ms }
        }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 30))
    }

    // MARK: Elements

    private var window: XCUIElement { app.windows.firstMatch }
    private var editor: XCUIElement { app.textViews["editor"] }
    private var editorText: String { (editor.value as? String) ?? "" }
    private var cursor: String { (app.staticTexts["cursorPosition"].value as? String) ?? "" }
    private var webView: XCUIElement { app.webViews.firstMatch }

    /// The two find bars, told apart by where they are: the editor's is in the editor's scroll
    /// view, the preview's sits over the web view.
    enum Pane { case editor, preview }
    private func field(_ pane: Pane) -> XCUIElement {
        switch pane {
        case .editor:
            return editorBar.searchFields.firstMatch
        case .preview:
            let left = webView.exists ? webView.frame.minX : 0
            return app.searchFields.matching(NSPredicate { element, _ in
                ((element as? XCUIElementAttributes)?.frame.minX ?? 0) >= left - 1
            }).firstMatch
        }
    }
    private func count(_ pane: Pane) -> String {
        let label = field(pane).staticTexts.firstMatch
        return label.exists ? (label.value as? String) ?? "" : ""
    }
    private var editorBar: XCUIElement { app.scrollViews.containing(.textView, identifier: "editor").firstMatch }
    private var replaceField: XCUIElement {
        editorBar.textFields.matching(NSPredicate(format: "placeholderValue == 'Replace'")).firstMatch
    }

    @discardableResult
    private func waitFor(_ description: @autoclosure () -> String, timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        let ok = condition()
        XCTAssertTrue(ok, description())
        return ok
    }

    private func option(_ title: String, in pane: Pane) {
        field(pane).buttons["search"].click()
        let item = app.menuItems[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(title) in the find options menu")
        item.click()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var darkAppearance = false
    private var appearanceName: String { darkAppearance ? "dark" : "light" }

    // MARK: Editor

    /// Cmd-F opens the bar in the editor with its field focused, the count shows, Return and
    /// Cmd-G / Shift-Cmd-G cycle (wrapping), Esc closes the bar and the editor has focus again,
    /// and Cmd-E uses the selection.
    func testEditorFindBar() throws {
        try launch(Self.small, dark: darkAppearance)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(field(.editor).waitForExistence(timeout: 5), "Cmd-F opens the editor's find bar")
        XCTAssertFalse(field(.preview).exists, "and not the preview's")
        XCTAssertEqual(field(.editor).value(forKey: "hasKeyboardFocus") as? Bool, true, "its field has focus")
        app.typeText("needle")
        waitFor("match count") { count(.editor) == "4" }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        shot("editor-find-\(appearanceName)")

        // While the field has focus, typing makes the first match current, and Return, Cmd-G and
        // Shift-Cmd-G move the current match (AppKit's incremental search: the yellow marker
        // moves and the editor scrolls to it); the editor selects it when the bar closes.
        app.typeKey(.return, modifierFlags: [])                       // 2nd
        app.typeKey("g", modifierFlags: .command)                     // 3rd
        app.typeKey("g", modifierFlags: .command)                     // 4th
        app.typeKey("g", modifierFlags: .command)                     // wraps to the 1st
        app.typeKey("g", modifierFlags: [.command, .shift])           // back to the 4th
        app.typeKey("g", modifierFlags: [.command, .shift])           // 3rd
        XCTAssertEqual(count(.editor), "4", "the count stays shown")
        app.typeKey(.escape, modifierFlags: [])
        waitFor("Esc closes the bar") { !field(.editor).exists }
        waitFor("and the editor selects the current match: the 3rd (got \(cursor))") { cursor.hasPrefix("Ln 5, Col 14") }

        // With the editor focused (bar closed), Cmd-G and Shift-Cmd-G select matches directly.
        for expected in ["Ln 7, Col 6", "Ln 3, Col 7", "Ln 5, Col 1"] {
            app.typeKey("g", modifierFlags: .command)
            waitFor("Cmd-G selects \(expected) (got \(cursor))") { cursor.hasPrefix(expected) }
        }
        app.typeKey("g", modifierFlags: [.command, .shift])
        waitFor("Shift-Cmd-G goes back (got \(cursor))") { cursor.hasPrefix("Ln 3, Col 7") }
        app.typeKey("g", modifierFlags: [.command, .shift])
        waitFor("and wraps (got \(cursor))") { cursor.hasPrefix("Ln 7, Col 6") }
        app.typeText("pin")
        waitFor("focus is back in the editor: typing replaces the selected match") { editorText.hasSuffix("last pin\n") }
        app.typeKey("z", modifierFlags: .command)
        waitFor("undo") { editorText == Self.small }

        // Cmd-E: select "Needle" (Ln 5), use it for Find, Cmd-G finds the next one.
        editor.typeKey(.upArrow, modifierFlags: .command)
        for _ in 0..<4 { editor.typeKey(.downArrow, modifierFlags: []) }
        editor.typeKey(.rightArrow, modifierFlags: [.option, .shift])
        app.typeKey("e", modifierFlags: .command)
        app.typeKey("g", modifierFlags: .command)
        waitFor("Cmd-E then Cmd-G finds the next match of the selection (got \(cursor))") { cursor.hasPrefix("Ln 5, Col 14") }
        app.typeKey("f", modifierFlags: .command)
        waitFor("the bar shows the selection as its search") { (field(.editor).value as? String) == "Needle" }
    }

    func testEditorFindBarDark() throws {
        darkAppearance = true
        try testEditorFindBar()
    }

    /// Replace, Replace All as one undo step, and the bar's Ignore Case and Full Word options
    /// (the system bar has no regular expressions; its menu offers Contains, Starts With and
    /// Full Word).
    func testEditorReplace() throws {
        try launch(Self.small)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        app.typeKey("f", modifierFlags: [.command, .option])
        let find = field(.editor), replace = replaceField
        XCTAssertTrue(replace.waitForExistence(timeout: 5), "Option-Cmd-F opens the replace bar")
        find.click()
        find.typeKey("a", modifierFlags: .command)
        find.typeText("needle")
        waitFor("4 matches (Ignore Case and Contains are the defaults; got \(count(.editor)))") { count(.editor) == "4" }
        replace.click()
        replace.typeText("pin")
        editorBar.buttons["Replace"].click()
        waitFor("Replace replaces the current match (the first) only (\(editorText.debugDescription))") {
            editorText == "# Find\n\nalpha pin beta\n\nNeedle gamma needles\n\nlast needle\n"
        }
        editorBar.buttons["All"].click()
        waitFor("Replace All replaces the rest (\(editorText.debugDescription))") {
            editorText == "# Find\n\nalpha pin beta\n\npin gamma pins\n\nlast pin\n"
        }
        app.typeKey(.escape, modifierFlags: [])
        waitFor("Esc closes the bar") { !replace.exists }
        app.typeKey("z", modifierFlags: .command)
        waitFor("one undo undoes all of Replace All (\(editorText.debugDescription))") {
            editorText == "# Find\n\nalpha pin beta\n\nNeedle gamma needles\n\nlast needle\n"
        }
        app.typeKey("z", modifierFlags: .command)
        waitFor("and one more the single Replace") { editorText == Self.small }

        // Case and whole word.
        app.typeKey("f", modifierFlags: [.command, .option])
        XCTAssertTrue(replace.waitForExistence(timeout: 5))
        XCTAssertEqual(find.value as? String, "needle", "the bar keeps the search")
        find.click()
        find.typeKey("a", modifierFlags: .command)
        find.typeText("needle")
        waitFor("4 matches again") { count(.editor) == "4" }
        option("Ignore Case", in: .editor)
        waitFor("case-sensitive: Needle no longer matches (got \(count(.editor)))") { count(.editor) == "3" }
        option("Full Word", in: .editor)
        waitFor("full word: needles no longer matches (got \(count(.editor)))") { count(.editor) == "2" }
        shot("editor-replace-options")
        editorBar.buttons["All"].click()
        waitFor("Replace All honours both (\(editorText.debugDescription))") {
            editorText == "# Find\n\nalpha pin beta\n\nNeedle gamma needles\n\nlast pin\n"
        }
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("z", modifierFlags: .command)
        waitFor("one undo") { editorText == Self.small }
        // Back to the defaults (the options are kept between launches).
        app.typeKey("f", modifierFlags: .command)
        field(.editor).typeKey("a", modifierFlags: .command)
        field(.editor).typeText("needle")
        option("Ignore Case", in: .editor)
        option("Contains", in: .editor)
        waitFor("defaults restored") { count(.editor) == "4" }
    }

    // MARK: Preview

    /// A long page: two matches at the top, one in the middle and one at the bottom.
    static let long: String = {
        var text = "# Find\n\nfirst needle here\n\nsecond needle here\n\n"
        for i in 1...120 { text += "Paragraph \(i) of filler text.\n\n" }
        text += "middle needle\n\n"
        for i in 121...240 { text += "Paragraph \(i) of filler text.\n\n" }
        return text + "last needle\n"
    }()

    /// Cmd-F in the preview opens its own bar; every match is highlighted; Return, Cmd-G and
    /// Shift-Cmd-G scroll to the current match; Esc closes the bar and the preview keeps focus.
    func testPreviewFind() throws {
        try launch(Self.long, dark: darkAppearance, trace: "preview-\(appearanceName)")
        let first = webView.staticTexts["first needle here"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.click()
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(field(.preview).waitForExistence(timeout: 5), "Cmd-F opens the preview's find bar")
        XCTAssertFalse(field(.editor).exists, "and not the editor's")
        XCTAssertGreaterThanOrEqual(field(.preview).frame.minY, app.toolbars.firstMatch.frame.maxY - 1,
                                    "the bar is below the toolbar, not under it")
        app.typeText("needle")
        waitFor("match count") { count(.preview) == "4" }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let picture = window.screenshot()
        shot("preview-find-\(appearanceName)")
        // Every match is highlighted (yellow; the current one orange), in either appearance; a
        // paragraph without a match isn't.
        let current = pixels(in: first.frame, of: picture)
        let other = pixels(in: webView.staticTexts["second needle here"].frame, of: picture)
        let plain = pixels(in: webView.staticTexts["Paragraph 1 of filler text."].frame, of: picture)
        XCTAssertGreaterThan(current.tinted, 200, "the current match is highlighted")
        XCTAssertGreaterThan(other.tinted, 200, "the other match is highlighted")
        XCTAssertEqual(plain.tinted, 0, "a paragraph without a match isn't")

        // The web view reports the whole page as its frame; what's on screen is its scroll view's.
        let visible = app.scrollViews.containing(.webView, identifier: nil).firstMatch.frame
        func onScreen(_ text: String) -> Bool {
            let frame = webView.staticTexts[text].frame
            return frame.minY >= visible.minY && frame.maxY <= visible.maxY
        }
        XCTAssertFalse(onScreen("last needle"))
        app.typeKey(.return, modifierFlags: [])
        app.typeKey("g", modifierFlags: .command)
        waitFor("Cmd-G scrolls to the middle match") { onScreen("middle needle") }
        app.typeKey("g", modifierFlags: .command)
        waitFor("and to the last") { onScreen("last needle") }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        shot("preview-find-current-\(appearanceName)")
        app.typeKey("g", modifierFlags: [.command, .shift])
        waitFor("Shift-Cmd-G goes back") { onScreen("middle needle") }

        app.typeKey(.escape, modifierFlags: [])
        waitFor("Esc closes the bar") { !field(.preview).exists }
        app.typeKey(.end, modifierFlags: [])
        waitFor("focus is back in the preview: End scrolls the page") { onScreen("last needle") }
        app.typeKey("f", modifierFlags: .command)
        waitFor("focus stayed in the preview: Cmd-F opens its bar again") { field(.preview).exists }
        XCTAssertFalse(field(.editor).exists)
        XCTAssertFalse(app.buttons["All"].exists, "no Replace in the preview")
    }

    func testPreviewFindDark() throws {
        darkAppearance = true
        try testPreviewFind()
    }

    /// Inside `rect` (screen points) of a window screenshot: the number of pixels tinted yellow or
    /// orange (the find highlights), over a light or a dark page.
    private func pixels(in rect: CGRect, of screenshot: XCUIScreenshot) -> (tinted: Int, unused: Int) {
        guard let source = screenshot.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 0) }
        // Drawn into 8-bit RGBA: screenshots can come in other pixel formats.
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let cg = context.makeImage(), let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0) }
        let scale = CGFloat(cg.width) / window.frame.width
        let origin = window.frame.origin
        let x0 = max(0, Int((rect.minX - origin.x) * scale)), x1 = min(cg.width, Int((rect.maxX - origin.x) * scale))
        let y0 = max(0, Int((rect.minY - origin.y) * scale)), y1 = min(cg.height, Int((rect.maxY - origin.y) * scale))
        let bpp = cg.bitsPerPixel / 8
        var tinted = 0
        for y in y0..<max(y0, y1) {
            for x in x0..<max(x0, x1) {
                let p = bytes + y * cg.bytesPerRow + x * bpp
                let (r, g, b) = (Int(p[0]), Int(p[1]), Int(p[2]))
                if r - b > 70 && g - b > 50 { tinted += 1 }
            }
        }
        return (tinted, 0)
    }

    // MARK: Large documents

    /// A document of about `bytes` with FINDEND in its last paragraph, and that paragraph's line.
    static func document(bytes: Int) -> (text: String, endLine: Int) {
        var text = "# Large\n\n"
        var line = 3, i = 0
        let words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet"]
        while text.utf8.count < bytes {
            i += 1
            text += "Paragraph \(i): \(words[i % 10]) \(words[(i * 7) % 10]) with *emphasis*, `code` and a [link](https://example.com/\(i)) in it.\n\n"
            line += 2
        }
        text += "The very last paragraph holds FINDEND.\n"
        return (text, line)
    }

    /// Time to the first match in a 10 MB document, editor and preview, with a 10 KB document as
    /// the baseline for the UI test's own overhead. With HASHMARK_TRACE_DIR set, the app's stall
    /// probe records main-thread freezes over 100 ms with wall-clock times; each find is followed
    /// by a quiet window (no queries: the UI test's own accessibility snapshots run on the app's
    /// main thread), printed as FIND-WINDOW lines, so a freeze in a window is the find's own.
    func testFindTimingIn10MBDocument() throws {
        for (name, size) in [("10KB", 10_000), ("10MB", 10_000_000)] {
            let (text, endLine) = Self.document(bytes: size)
            try launch(text, trace: "find-\(name)")
            XCTAssertTrue(editor.waitForExistence(timeout: 30))
            waitFor("document loaded", timeout: 60) { (app.staticTexts["wordCount"].value as? String ?? "").contains("words") }
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            func quiet(_ label: String, _ seconds: TimeInterval = 3, _ body: () -> Void) {
                let start = Date().timeIntervalSinceReferenceDate
                body()
                RunLoop.current.run(until: Date().addingTimeInterval(seconds))
                print(String(format: "FIND-WINDOW %@ %@ %.3f %.3f", name, label, start, Date().timeIntervalSinceReferenceDate))
            }

            /// Types the word into the focused find field and waits for the count: returns the
            /// typing time and the time from the last key to the count showing (the search done).
            func timedSearch(_ pane: Pane) -> (typing: TimeInterval, toCount: TimeInterval) {
                field(pane).typeKey("a", modifierFlags: .command)
                let t0 = Date()
                app.typeText("FINDEND")
                let typed = Date()
                waitFor("\(pane) count (\(count(pane)))", timeout: 60) { count(pane) == "1" }
                return (typed.timeIntervalSince(t0), Date().timeIntervalSince(typed))
            }

            // Editor.
            editor.click()
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(field(.editor).waitForExistence(timeout: 5))
            let editorTimes = timedSearch(.editor)
            field(.editor).typeKey("a", modifierFlags: .command)
            quiet("editor-typing") { app.typeText("FINDEND") }
            // The same key press as the preview's Return below, for comparison.
            quiet("editor-return") { app.typeKey(.return, modifierFlags: []) }
            let t = Date()
            print(String(format: "FIND-MARK %@ esc %.3f", name, t.timeIntervalSinceReferenceDate))
            quiet("editor-esc") { app.typeKey(.escape, modifierFlags: []) }
            waitFor("closing the bar selects the match (\(cursor), want Ln \(endLine))", timeout: 60) { cursor.hasPrefix("Ln \(endLine),") }
            let editorSelect = Date().timeIntervalSince(t)

            // Preview.
            app.scrollViews.containing(.webView, identifier: nil).firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(field(.preview).waitForExistence(timeout: 5))
            let previewTimes = timedSearch(.preview)
            field(.preview).typeKey("a", modifierFlags: .command)
            quiet("preview-typing") { app.typeText("FINDEND") }
            // (The preview's search times are in the app's trace: "preview find answered".)
            quiet("preview-return") { app.typeKey(.return, modifierFlags: []) }
            shot("find-\(name)-preview")
            print(String(format: "FIND-TIMING %@ editor: typing %.0f ms, last key to count %.0f ms, Esc to match selected %.0f ms; preview: typing %.0f ms, last key to count %.0f ms",
                         name, editorTimes.typing * 1000, editorTimes.toCount * 1000, editorSelect * 1000,
                         previewTimes.typing * 1000, previewTimes.toCount * 1000))
            app.terminate()
        }
    }
}
