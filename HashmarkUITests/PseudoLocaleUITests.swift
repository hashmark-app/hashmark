import XCTest

/// A double-length pseudo-locale: every catalog string is drawn twice as long, with marks around it,
/// so a layout that clips at the English width fails here. The app is launched in English otherwise;
/// only the catalog lookup is widened, through the same `String(localized:)` path.
final class PseudoLocaleUITests: XCTestCase {
    /// The UI-test runner is sandboxed and cannot write the repo. Screenshots land in TMPDIR
    /// under hashmark-l10n-shots/; the test log names that folder so they can be copied to build/l10n/.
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
    private var app: XCUIApplication!
    private var folder: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-pseudo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        app?.terminate()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    func testDoubledStringsStillFitTheWindow() throws {
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_VIEW_MODE"] = "1"
        app.launchEnvironment["HASHMARK_PSEUDO_LOCALE"] = "1"
        app.launch()

        // Menu titles are catalog strings. Doubled, they are wider than English and still open.
        let menuBar = app.menuBars.firstMatch
        let fileMenu = menuBar.menuBarItems.matching(NSPredicate(format: "title CONTAINS %@", "⟦FileFile⟧")).firstMatch
        XCTAssertTrue(fileMenu.waitForExistence(timeout: 10), "File menu was not widened")
        XCTAssertGreaterThan(fileMenu.frame.width, 40, "doubled File menu title has no extra width")
        XCTAssertLessThan(fileMenu.frame.maxX, 400, "doubled File menu runs off the menu bar: \(fileMenu.frame)")
        try save(XCUIScreen.main.screenshot(), name: "mac-menu-bar")
        fileMenu.click()
        let openItem = app.menuItems.matching(NSPredicate(format: "title CONTAINS %@", "⟦Open…Open…⟧")).firstMatch
        XCTAssertTrue(openItem.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(openItem.frame.width, 500, "doubled Open item is unreasonably wide: \(openItem.frame)")
        try save(XCUIScreen.main.screenshot(), name: "mac-file-menu")

        // A new document shows the doubled status text, still inside the window.
        let newItem = app.menuItems.matching(NSPredicate(format: "identifier == %@", "newDocument:")).firstMatch
        XCTAssertTrue(newItem.waitForExistence(timeout: 2))
        newItem.click()
        let window = app.windows.firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10), "new document window did not appear")
        let saved = window.staticTexts["savedState"]
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        let value = (saved.value as? String) ?? saved.label
        XCTAssertTrue(value.contains("⟦"), "pseudo-locale did not widen the status: \(value)")
        XCTAssertLessThanOrEqual(saved.frame.maxX, window.frame.maxX + 1, "doubled status text runs past the window")
        XCTAssertGreaterThanOrEqual(saved.frame.minX, window.frame.minX - 1)
        // The status line is one row of text; a doubled string that clips vertically is taller than the bar.
        XCTAssertLessThanOrEqual(saved.frame.height, 28, "status text is clipped vertically: \(saved.frame)")
        let words = window.staticTexts["wordCount"]
        XCTAssertTrue(words.exists, "word count is missing")
        XCTAssertFalse(saved.frame.intersects(words.frame), "status labels overlap: \(saved.frame) vs \(words.frame)")
        try save(window.screenshot(), name: "mac-window")
    }
}
