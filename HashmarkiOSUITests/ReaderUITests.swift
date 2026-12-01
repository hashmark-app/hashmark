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
