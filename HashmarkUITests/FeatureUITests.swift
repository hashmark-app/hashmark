import XCTest

/// End-to-end tests of the editor features, with real input events.
final class FeatureUITests: XCTestCase {

    private var app: XCUIApplication!
    private var folder: URL!
    private var fileURL: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestSigning.requireSameTeam()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("Guide.md")
    }

    override func tearDown() {
        app?.terminate()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    static let sample = """
    # Guide

    Intro with **bold**, `code` and $e^{i\\pi}+1=0$ :rocket:.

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

    ```mermaid
    graph LR
      A[Write] --> B[Preview]
    ```

    ## Last section

    The end.

    """

    private func launch(_ markdown: String = sample, mode: Int = 1, sidebar: Bool = false, environment: [String: String] = [:]) throws {
        try Data(markdown.utf8).write(to: fileURL)
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_OPEN_FILE"] = fileURL.path
        app.launchEnvironment["MDR_VIEW_MODE"] = String(mode)
        app.launchEnvironment["MDR_SIDEBAR"] = sidebar ? "1" : "0"
        // MDR_APPEARANCE (TEST_RUNNER_MDR_APPEARANCE for xcodebuild): run in light or dark.
        if let appearance = ProcessInfo.processInfo.environment["MDR_APPEARANCE"] { app.launchEnvironment["MDR_APPEARANCE"] = appearance }
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10))
    }

    private var editor: XCUIElement { app.textViews["editor"] }
    private var editorText: String { (editor.value as? String) ?? "" }
    private var window: XCUIElement { app.windows.firstMatch }

    private func screenshot(_ name: String, screen: Bool = false) {
        let attachment = XCTAttachment(screenshot: screen ? XCUIScreen.main.screenshot() : window.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitFor(_ description: String, timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(condition(), description)
    }

    func testRenderedFeaturesAndStatusBar() throws {
        try launch(mode: 2)
        let preview = app.webViews.firstMatch
        XCTAssertTrue(preview.staticTexts["Guide"].waitForExistence(timeout: 10))
        XCTAssertTrue(preview.staticTexts.containing(NSPredicate(format: "value CONTAINS 'Tip'")).firstMatch.waitForExistence(timeout: 10),
                      "GitHub alert title")
        // WebKit exposes an <img> of an SVG with text as a group, labelled with its alt text and
        // holding the diagram's own text: the diagram is drawn when that has its node labels.
        let diagram = preview.descendants(matching: .any).matching(NSPredicate(format: "label == 'Diagram'")).firstMatch
        waitFor("Mermaid diagram drawn", timeout: 20) {
            diagram.exists && diagram.staticTexts["Write"].exists && diagram.staticTexts["Preview"].exists
        }
        let words = app.staticTexts["wordCount"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        XCTAssertTrue((words.value as? String ?? "").contains("words"), "\(String(describing: words.value))")
        XCTAssertEqual(app.staticTexts["savedState"].value as? String, "Saved")
        screenshot("rendered-features")
    }

    func testOutlineSidebarJumpsAndQuickOpen() throws {
        try Data("# Other file\n\nNeedle in here.\n".utf8).write(to: folder.appendingPathComponent("Other.md"))
        try launch(mode: 0, sidebar: true)
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let outline = app.outlines["sidebarList"]
        XCTAssertTrue(outline.waitForExistence(timeout: 5))
        let lastSection = outline.staticTexts["Last section"]
        XCTAssertTrue(lastSection.waitForExistence(timeout: 10), "outline lists headings")
        lastSection.click()
        let position = app.staticTexts["cursorPosition"]
        waitFor("caret jumped to the heading's line") { (position.value as? String ?? "").hasPrefix("Ln 29,") }
        screenshot("outline-sidebar")

        // Files tab + search across files.
        // A select-one segmented control is a radio group to accessibility.
        app.radioGroups["sidebarTabs"].radioButtons["Files"].click()
        XCTAssertTrue(outline.staticTexts["Other.md"].waitForExistence(timeout: 5))
        let search = app.searchFields["sidebarSearch"]
        search.click()
        search.typeText("Needle")
        XCTAssertTrue(outline.staticTexts["Needle in here."].waitForExistence(timeout: 10), "content search hit")
        screenshot("files-search")

        // Open Quickly (⇧⌘O).
        app.typeKey("o", modifierFlags: [.command, .shift])
        let field = app.searchFields["quickOpenField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("other")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        screenshot("quick-open", screen: true)
        field.typeKey(.return, modifierFlags: [])
        waitFor("Other.md opened") { app.windows.matching(NSPredicate(format: "title CONTAINS 'Other'")).count > 0 }
    }

    func testCommandPaletteRunsCommands() throws {
        try launch("hello world\n", mode: 0)
        editor.click()
        editor.typeKey("a", modifierFlags: .command)
        app.typeKey("p", modifierFlags: [.command, .shift])
        let field = app.searchFields["commandPaletteField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("bold")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        screenshot("command-palette", screen: true)
        field.typeKey(.return, modifierFlags: [])
        waitFor("Bold applied through the palette") { editorText.hasPrefix("**hello world") }
    }

    func testEditTableCellInPreview() throws {
        try launch(mode: 1)
        let preview = app.webViews.firstMatch
        let apple = preview.staticTexts["Apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        apple.click()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.typeKey("a", modifierFlags: .command) // select the cell's text
        app.typeText("Banana")
        app.typeKey(.tab, modifierFlags: [])
        waitFor("Cell edit reached the source, still aligned") {
            editorText.contains("| Banana | 3   |") && editorText.contains("| Fruit  | Qty |")
        }
        app.typeKey("a", modifierFlags: .command)
        app.typeText("7")
        app.typeKey(.return, modifierFlags: [])
        waitFor("Tab moved to the next cell") { editorText.contains("| Banana | 7   |") }
        screenshot("table-edited")
        app.typeKey("z", modifierFlags: .command)
        waitFor("Undo works for table edits") { editorText.contains("| Banana | 3   |") }
    }

    func testLiveModeAndFocusMode() throws {
        try launch(mode: 3, environment: ["MDR_FOCUS": "1"])
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(editorText, Self.sample, "Live mode never changes the text")
        screenshot("live-mode")
        editor.click()
        editor.typeKey(.downArrow, modifierFlags: .command)
        editor.typeText("Typed in **live** mode")
        waitFor("typing works in live mode") { editorText.hasSuffix("Typed in **live** mode") }
        screenshot("live-mode-editing")
    }

    /// Captures the Finder Quick Look panel opened by scripts (set QL_CAPTURE=1); skipped otherwise.
    func testCaptureQuickLookPanel() throws {
        guard ProcessInfo.processInfo.environment["QL_CAPTURE"] == "1" else { throw XCTSkip("manual capture only") }
        screenshot("quick-look", screen: true)
    }
}
