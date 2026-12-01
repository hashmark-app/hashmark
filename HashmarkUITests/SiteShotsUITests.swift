import XCTest

/// The website's screenshots (docs/site-shots/), in light and dark, of one sample document.
/// Skipped unless SITE_SHOTS_FILE (TEST_RUNNER_SITE_SHOTS_FILE for xcodebuild) names it; see
/// docs/site-shots/README.md. The pictures are attachments of the test result.
final class SiteShotsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var file: String!

    override func setUpWithError() throws {
        guard let file = ProcessInfo.processInfo.environment["SITE_SHOTS_FILE"] else { throw XCTSkip("site shots only") }
        self.file = file
        continueAfterFailure = false
    }

    override func tearDown() { app?.terminate() }

    private func launch(dark: Bool, _ environment: [String: String] = [:]) {
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_OPEN_FILE"] = file
        app.launchEnvironment["MDR_VIEW_MODE"] = "1"
        app.launchEnvironment["MDR_SIDEBAR"] = "0"
        app.launchEnvironment["MDR_APPEARANCE"] = dark ? "dark" : "light"
        for (key, value) in environment { app.launchEnvironment[key] = value }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
    }

    private var mainWindow: XCUIElement {
        app.windows.containing(.textView, identifier: "editor").firstMatch
    }

    /// The preview has drawn everything: the diagram (with its node labels) and the math.
    private func waitUntilDrawn() {
        let preview = app.webViews.firstMatch
        let diagram = preview.descendants(matching: .any).matching(NSPredicate(format: "label == 'Diagram'")).firstMatch
        let deadline = Date().addingTimeInterval(30)
        while !(diagram.exists && diagram.staticTexts["Heights"].exists) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(diagram.exists, "the diagram is drawn")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5)) // math and fonts settle
    }

    private func keep(_ screenshot: XCUIScreenshot, _ name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 1. The main window in Split view, with the toolbar.
    func testHero() {
        for dark in [false, true] {
            launch(dark: dark)
            waitUntilDrawn()
            keep(mainWindow.screenshot(), "hero-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    /// 2a. Quick Look (what Finder's space bar shows), drawn by Hashmark's Quick Look extension.
    func testQuickLook() {
        for dark in [false, true] {
            launch(dark: dark, ["MDR_QUICK_LOOK": "1"])
            let panel = app.windows.matching(NSPredicate(format: "NOT (identifier == 'MarkdownDocumentWindow')")).allElementsBoundByIndex
                .first { $0.frame.size != mainWindow.frame.size && $0.frame.width > 300 }
            XCTAssertNotNil(panel, "the Quick Look panel is open\n\(app.debugDescription)")
            RunLoop.current.run(until: Date().addingTimeInterval(4)) // the extension draws the page
            if let panel { keep(panel.screenshot(), "quicklook-\(dark ? "dark" : "light")") }
            app.terminate()
        }
    }
}
