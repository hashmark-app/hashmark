import XCTest

/// Editing through the accessibility system: the Edit button, the Edit / Split / Preview control
/// on iPad, ⌘1–3, the preview following the text, and ⌘B writing Markdown.
final class EditorUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func launch(mode: String? = nil, appearance: String = "light") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = appearance
        if let mode { app.launchEnvironment["HASHMARK_UITEST_MODE"] = mode }
        app.launch()
        return app
    }

    private func page(_ app: XCUIApplication) -> XCUIElement { app.webViews["reader.page"] }
    private func editor(_ app: XCUIApplication) -> XCUIElement { app.textViews["editor.text"] }

    /// The reader opens in Preview; Edit shows the source; Done (iPhone) or Preview (iPad) goes back.
    func testEditButtonEntersTheEditorAndBack() throws {
        let app = launch()
        XCTAssertTrue(page(app).staticTexts["Tidepool"].waitForExistence(timeout: 20), "opens as a reader")
        XCTAssertFalse(editor(app).exists)

        if isPad {
            let modes = app.segmentedControls["document.mode"]
            XCTAssertTrue(modes.waitForExistence(timeout: 5))
            XCTAssertTrue(modes.buttons["Preview"].isSelected)
            modes.buttons["Edit"].tap()
        } else {
            XCTAssertFalse(app.segmentedControls["document.mode"].exists, "no Split on iPhone")
            app.buttons["document.edit"].tap()
        }
        XCTAssertTrue(editor(app).waitForExistence(timeout: 5), "the editor")
        XCTAssertTrue((editor(app).value as? String)?.hasPrefix("# Tidepool\n\nA small library") == true, "the Markdown source")
        XCTAssertFalse(page(app).exists, "the editor alone")

        if isPad {
            app.segmentedControls["document.mode"].buttons["Preview"].tap()
        } else {
            app.buttons["document.done"].tap()
            XCTAssertTrue(app.buttons["document.edit"].waitForExistence(timeout: 5), "Edit again")
        }
        XCTAssertTrue(page(app).waitForExistence(timeout: 5))
        XCTAssertTrue(editor(app).waitForNonExistence(timeout: 5))
    }

    /// iPad: the editor on the left, the preview on the right, and the preview follows typing.
    func testSplitShowsBothAndThePreviewFollowsTyping() throws {
        guard isPad else { throw XCTSkip("Split needs a regular width (iPad)") }
        let app = launch()
        XCTAssertTrue(page(app).staticTexts["Tidepool"].waitForExistence(timeout: 20))
        app.segmentedControls["document.mode"].buttons["Split"].tap()
        let editor = editor(app), page = page(app)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue(page.exists)
        XCTAssertLessThanOrEqual(editor.frame.maxX, page.frame.minX + 1, "editor left, preview right")
        XCTAssertEqual(editor.frame.minY, page.frame.minY, accuracy: 1, "side by side")
        XCTAssertGreaterThan(editor.frame.width, 300)
        XCTAssertGreaterThan(page.frame.width, 300)

        XCTAssertTrue(editor.isHittable)
        editor.tap()
        app.typeKey(.downArrow, modifierFlags: .command) // the end of the text
        editor.typeText("\n\nFresh words from the editor.\n")
        XCTAssertTrue(page.staticTexts["Fresh words from the editor."].waitForExistence(timeout: 10), "the preview follows")
        XCTAssertTrue((editor.value as? String)?.hasSuffix("Fresh words from the editor.\n") == true)
    }

    /// ⌘1 Edit, ⌘2 Split, ⌘3 Preview; ⌘B writes bold Markdown.
    func testKeyboardShortcuts() throws {
        guard isPad else { throw XCTSkip("Hardware keyboard shortcuts are exercised on iPad") }
        let app = launch()
        XCTAssertTrue(page(app).staticTexts["Tidepool"].waitForExistence(timeout: 20))
        let modes = app.segmentedControls["document.mode"]

        app.typeKey("1", modifierFlags: .command)
        XCTAssertTrue(editor(app).waitForExistence(timeout: 5))
        XCTAssertTrue(page(app).waitForNonExistence(timeout: 5))
        XCTAssertTrue(modes.buttons["Edit"].isSelected)

        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(page(app).waitForExistence(timeout: 5))
        XCTAssertTrue(editor(app).exists)
        XCTAssertTrue(modes.buttons["Split"].isSelected)

        app.typeKey("3", modifierFlags: .command)
        XCTAssertTrue(editor(app).waitForNonExistence(timeout: 5))
        XCTAssertTrue(page(app).exists)
        XCTAssertTrue(modes.buttons["Preview"].isSelected)

        app.typeKey("1", modifierFlags: .command)
        let editor = editor(app)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        app.typeKey(.downArrow, modifierFlags: .command)
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(NSPredicate(format: "value ENDSWITH %@", "**bold text**").evaluate(with: editor) ||
                      waitFor(editor, valueEndingWith: "**bold text**"), "⌘B writes Markdown: \(editor.value ?? "")")
        app.typeKey("s", modifierFlags: .command) // saves; nothing to see, nothing must go wrong
        XCTAssertTrue(editor.exists)
    }

    private func waitFor(_ element: XCUIElement, valueEndingWith suffix: String) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value ENDSWITH %@", suffix), object: element)
        return XCTWaiter.wait(for: [expectation], timeout: 5) == .completed
    }

    /// The editor passes the same audits as the reader (contrast, hit areas, Dynamic Type, labels).
    func testEditorAccessibilityAudit() throws {
        for appearance in ["light", "dark"] {
            let app = launch(mode: isPad ? "split" : "edit", appearance: appearance)
            XCTAssertTrue(editor(app).waitForExistence(timeout: 20))
            if isPad { XCTAssertTrue(page(app).staticTexts["Tidepool"].waitForExistence(timeout: 20)) }
            let page = page(app)
            try app.performAccessibilityAudit { issue in
                // As in ReaderUITests: runs of the document's own text, which aren't controls.
                if issue.auditType == .hitRegion, issue.element?.elementType == .staticText { return true }
                if issue.auditType == .sufficientElementDescription, issue.compactDescription == "Label not human-readable",
                   let element = issue.element, element.elementType == .staticText,
                   page.staticTexts.matching(NSPredicate(format: "label == %@", element.label)).count > 0 { return true }
                print("AUDIT ISSUE (\(appearance)): \(issue.compactDescription) | \(issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) \($0.frame)" } ?? "no element")")
                return false
            }
            app.terminate()
        }
    }
}
