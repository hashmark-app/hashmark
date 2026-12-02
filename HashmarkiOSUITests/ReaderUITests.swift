import XCTest

/// The reader on a sample document, through the accessibility system.
final class ReaderUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(appearance: String, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = appearance
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        XCTAssertTrue(app.webViews["reader.page"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.webViews["reader.page"].staticTexts["Tidepool"].waitForExistence(timeout: 20), "document shown")
        XCTAssertTrue(app.navigationBars.staticTexts["Sample"].exists, "the document's name, without .md, as the title")
        return app
    }

    /// Every audit (contrast, hit areas, Dynamic Type, labels, traits…); each issue names its element.
    /// Two exceptions, both about the document's own text, never the app's controls:
    /// - a hit-area issue on plain text: WebKit exposes runs of text as separate elements (the "."
    ///   after `code` is one, 5 points wide); they aren't controls and have no hit area to enlarge;
    /// - "label not human-readable" on text of the document (a line of its source code): it's
    ///   read exactly as written, which is what a VoiceOver user reading code wants.
    private func audit(_ app: XCUIApplication) throws {
        let page = app.webViews["reader.page"]
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            if issue.auditType == .hitRegion, element?.elementType == .staticText { return true }
            if issue.auditType == .sufficientElementDescription, issue.compactDescription == "Label not human-readable",
               let element, element.elementType == .staticText,
               page.staticTexts.matching(NSPredicate(format: "label == %@", element.label)).count > 0 { return true }
            print("AUDIT ISSUE: \(issue.compactDescription) | \(element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) \($0.frame)" } ?? "no element")")
            return false
        }
    }

    func testAccessibilityAuditLight() throws {
        try audit(launch(appearance: "light"))
    }

    func testAccessibilityAuditDark() throws {
        try audit(launch(appearance: "dark"))
    }

    func testAccessibilityAuditLargestText() throws {
        try audit(launch(appearance: "light", textSize: "UICTContentSizeCategoryAccessibilityXXXL"))
    }

    /// Double-length catalog strings still fit the navigation bar and the outline.
    func testPseudoLocaleNothingTruncated() throws {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = "light"
        app.launchEnvironment["HASHMARK_PSEUDO_LOCALE"] = "1"
        app.launch()
        XCTAssertTrue(app.webViews["reader.page"].waitForExistence(timeout: 20))
        let outline = app.buttons["reader.outline"]
        XCTAssertTrue(outline.waitForExistence(timeout: 10))
        XCTAssertTrue(outline.label.contains("⟦"), "outline control was not widened: \(outline.label)")
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.exists)
        XCTAssertLessThanOrEqual(outline.frame.maxX, bar.frame.maxX + 1, "widened control runs off the bar")
        XCTAssertGreaterThanOrEqual(outline.frame.minX, bar.frame.minX - 1)
        try save(app.screenshot(), name: "iphone-reader")
        outline.tap()
        let heading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "⟦")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "outline heading level was not widened")
        XCTAssertGreaterThan(heading.frame.height, 10)
        try save(app.screenshot(), name: "iphone-outline")
    }

    private func save(_ screenshot: XCUIScreenshot, name: String) throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("hashmark-l10n-shots", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name + ".png")
        try screenshot.pngRepresentation.write(to: url)
        print("L10N_SHOT \(url.path)")
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOutlineJumpsToAHeading() throws {
        let app = launch(appearance: "light")
        let outline = app.buttons["Outline"]
        XCTAssertTrue(outline.waitForExistence(timeout: 10))
        XCTAssertTrue(outline.isEnabled)
        outline.tap()
        let row = app.cells["Links, heading level 3"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "headings listed with their level")
        try audit(app)
        row.tap()
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(row.waitForNonExistence(timeout: 5), "the sheet closes")
        } else {
            XCTAssertTrue(row.exists, "the sidebar stays")
        }
        XCTAssertTrue(app.webViews["reader.page"].links["project page"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews["reader.page"].links["project page"].isHittable, "scrolled to the heading")
    }
}
