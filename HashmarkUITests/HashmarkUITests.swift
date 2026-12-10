import XCTest

/// Drives the real app with real keyboard/mouse events.
final class HashmarkUITests: XCTestCase {

    private var app: XCUIApplication!
    private var fileURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestSigning.requireSameTeam()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mdr-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("UITest.md")
    }

    override func tearDown() {
        app?.terminate()
        if let fileURL { try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent()) }
    }

    private func launch(with markdown: String, mode: Int = 1, vim: Bool = false, remoteMedia: Bool = false) throws {
        try Data(markdown.utf8).write(to: fileURL)
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_OPEN_FILE"] = fileURL.path
        app.launchEnvironment["MDR_VIEW_MODE"] = String(mode)
        app.launchEnvironment["MDR_VIM"] = vim ? "1" : "0"
        app.launchEnvironment["MDR_REMOTE_MEDIA"] = remoteMedia ? "1" : "0"
        // MDR_APPEARANCE (TEST_RUNNER_MDR_APPEARANCE for xcodebuild): run in light or dark.
        if let appearance = ProcessInfo.processInfo.environment["MDR_APPEARANCE"] { app.launchEnvironment["MDR_APPEARANCE"] = appearance }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var editor: XCUIElement { app.textViews["editor"] }
    private var editorText: String { (editor.value as? String) ?? "" }

    private func waitFor(_ description: String, timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(condition(), description)
    }

    func testSaveRestoresDeletedDocument() throws {
        let markdown = "# Meeting notes\n\nKeep this draft.\n"
        try launch(with: markdown)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        try FileManager.default.removeItem(at: fileURL)
        let status = app.staticTexts["savedState"]
        waitFor("Window explains how to restore the file") {
            status.exists && (status.value as? String)?.contains("Save to restore") == true
        }
        XCTAssertEqual(editorText, markdown)
        screenshot("deleted-file")
        app.typeKey("s", modifierFlags: .command)
        waitFor("Save recreated the file") { (try? Data(contentsOf: self.fileURL)) == Data(markdown.utf8) }
        waitFor("Window reports saved") { status.value as? String == "Saved" }
    }

    func testEditPreviewTaskToggleUndoSaveAndPrint() throws {
        try launch(with: "# UI Test\n\n- [ ] first task\n- [x] second task\n\nSome *text*.\n")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertTrue(editorText.contains("# UI Test"))

        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        XCTAssertTrue(preview.staticTexts["UI Test"].waitForExistence(timeout: 10), "Heading should render in the preview")
        XCTAssertGreaterThan(preview.frame.width, app.windows.firstMatch.frame.width / 4, "Split view must give the preview a usable width")
        screenshot("1-split-view")

        // Type in the editor; the preview follows live.
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command) // end of document
        editor.typeText("\nLive **preview** works\n")
        XCTAssertTrue(preview.staticTexts.containing(NSPredicate(format: "value CONTAINS %@", "Live preview works")).firstMatch.waitForExistence(timeout: 10) || preview.staticTexts["Live preview works"].waitForExistence(timeout: 5), "Typed bold text should appear in the preview")

        // Click the first task checkbox in the rendered preview.
        let checkboxes = preview.checkBoxes
        XCTAssertTrue(checkboxes.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(checkboxes.count, 2)
        checkboxes.element(boundBy: 0).click()
        waitFor("Clicking the preview checkbox should check the task in the source") {
            editorText.contains("- [x] first task")
        }
        screenshot("2-task-checked")

        // Uncheck the second one too.
        checkboxes.element(boundBy: 1).click()
        waitFor("Second task unchecked") { editorText.contains("- [ ] second task") }

        // Undo restores the second task, redo re-applies.
        app.typeKey("z", modifierFlags: .command)
        waitFor("Undo restores the checkbox") { editorText.contains("- [x] second task") }
        app.typeKey("z", modifierFlags: [.command, .shift])
        waitFor("Redo re-applies the change") { editorText.contains("- [ ] second task") }

        // Save and verify the file on disk.
        app.typeKey("s", modifierFlags: .command)
        waitFor("File saved with edits") {
            let disk = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            return disk.contains("- [x] first task") && disk.contains("- [ ] second task") && disk.contains("Live **preview** works")
        }

        // View modes.
        app.typeKey("3", modifierFlags: .command)
        waitFor("Preview-only mode hides the editor") { !editor.isHittable }
        XCTAssertTrue(preview.isHittable)
        screenshot("3-preview-mode")
        // Checkboxes still work in preview-only mode.
        preview.checkBoxes.element(boundBy: 1).click()
        app.typeKey("1", modifierFlags: .command)
        waitFor("Editor-only mode shows the editor") { editor.isHittable }
        XCTAssertTrue(editorText.contains("- [x] second task"), "Toggle in preview-only mode must reach the source")
        screenshot("4-editor-mode")
        app.typeKey("2", modifierFlags: .command)

        // Print: the system print panel opens for the rendered document.
        app.typeKey("p", modifierFlags: .command)
        let printSheet = app.sheets.firstMatch
        XCTAssertTrue(printSheet.waitForExistence(timeout: 15), "Print panel should appear")
        screenshot("5-print-panel")
        printSheet.buttons["Cancel"].click()
        waitFor("Print panel dismissed") { !printSheet.exists }
    }

    func testHostileDocumentIsNeutralized() throws {
        let hostile = """
        # Safe Heading

        <script>document.body.innerHTML = 'PWNED-SCRIPT'</script>
        <img src=x onerror="document.body.innerHTML='PWNED-ONERROR'">
        <iframe srcdoc="<p>PWNED-IFRAME</p>"></iframe>
        <form><input type=text value="PWNED-FORM"><button>PWNED-BUTTON</button></form>
        [click me](javascript:alert(1))

        Still here.
        """
        try launch(with: hostile, mode: 2)
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.staticTexts["Safe Heading"].waitForExistence(timeout: 10))
        XCTAssertTrue(preview.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "Still here")).firstMatch.exists)
        for marker in ["PWNED-SCRIPT", "PWNED-ONERROR", "PWNED-IFRAME", "PWNED-BUTTON"] {
            XCTAssertFalse(preview.staticTexts[marker].exists, "\(marker) rendered")
        }
        XCTAssertEqual(preview.textFields.count, 0, "Forms/inputs must be stripped")
        XCTAssertEqual(preview.buttons.count, 0, "Buttons must be stripped")
        // The javascript: link is rendered as inert text; clicking it does nothing.
        let link = preview.staticTexts.matching(NSPredicate(format: "value CONTAINS %@", "click me")).firstMatch
        XCTAssertTrue(link.exists)
        link.click()
        XCTAssertTrue(preview.staticTexts["Safe Heading"].exists, "Preview must not navigate")
        screenshot("hostile-document")
    }

    func testNewDocumentAndFormattingShortcuts() throws {
        try launch(with: "", mode: 1)
        editor.click()
        app.typeKey("b", modifierFlags: .command)           // Bold placeholder
        editor.typeText("Strong")
        editor.typeKey(.rightArrow, modifierFlags: .command)
        editor.typeText("\n")
        app.typeKey("u", modifierFlags: [.command, .shift]) // Task list
        editor.typeText("todo item\n")
        editor.typeText("next item")
        waitFor("Formatting commands produce markdown") {
            editorText == "**Strong**\n- [ ] todo item\n- [ ] next item"
        }
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.checkBoxes.element(boundBy: 1).waitForExistence(timeout: 10))
        screenshot("formatting")
    }

    func testVimKeyBindings() throws {
        try launch(with: "one\ntwo\nthree\n", mode: 0, vim: true)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let status = app.staticTexts["vimStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "-- NORMAL --")

        editor.click()
        app.typeText("gg")
        app.typeText("dd")
        waitFor("dd deletes the first line") { editorText == "two\nthree\n" }
        app.typeText("u")
        waitFor("u undoes") { editorText == "one\ntwo\nthree\n" }

        app.typeText("jciwTWO")
        XCTAssertEqual(status.value as? String, "-- INSERT --")
        app.typeKey(.escape, modifierFlags: [])
        waitFor("ciw changes the word") { editorText == "one\nTWO\nthree\n" }
        XCTAssertEqual(status.value as? String, "-- NORMAL --")

        app.typeText("Gonew line")
        app.typeKey(.escape, modifierFlags: [])
        app.typeText("ggVjd")
        waitFor("Visual line delete") { editorText == "three\nnew line\n" }
        screenshot("vim-normal-mode")

        app.typeText(":w\r")
        waitFor(":w saves the file") {
            ((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "") == "three\nnew line\n"
        }

        // Turning Vim off from the Edit menu restores ordinary typing.
        app.menuBars.menuBarItems["Edit"].click()
        app.menuBars.menuItems["Vim Key Bindings"].click()
        waitFor("status bar hidden") { !status.exists || !status.isHittable }
        editor.click()
        editor.typeKey(.upArrow, modifierFlags: .command)
        editor.typeText("dd")
        waitFor("Without Vim, keys insert text") { editorText.hasPrefix("dd") }
    }

    func testRemoteVideoPlaysWhenClicked() throws {
        let server = try RecordingHTTPServer()
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent("mdr-ui-\(UUID().uuidString).mp4")
        try TestMovie.make(at: movie, width: 320, height: 240, frames: 150)
        defer { try? FileManager.default.removeItem(at: movie) }
        server.files["/clip.mp4"] = (try Data(contentsOf: movie), "video/mp4")

        try launch(with: "# Video\n\n\(server.base)/clip.mp4\n\nAfter.\n", mode: 2, remoteMedia: true)
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.staticTexts["Video"].waitForExistence(timeout: 10))
        waitFor("video requested over HTTP") { !server.requests.isEmpty }
        XCTAssertNotEqual(server.port, 0)
        for request in server.requests { XCTAssertNil(request.headers["referer"], "Referrer leaked") }

        let play = preview.buttons["Play"]
        XCTAssertTrue(play.waitForExistence(timeout: 15), "Native video controls should offer Play")
        screenshot("video-before-play")
        play.click()
        XCTAssertTrue(preview.buttons["Pause"].waitForExistence(timeout: 10), "Clicking Play should start playback")
        screenshot("video-playing")
        preview.buttons["Pause"].click()
        XCTAssertTrue(preview.buttons["Play"].waitForExistence(timeout: 10), "Pause should stop playback")
    }
}
