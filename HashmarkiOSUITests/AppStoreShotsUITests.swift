import XCTest

/// The App Store screenshots (docs/AppStore-shots), taken from the real app on the fictional
/// sample. Runs only when asked: TEST_RUNNER_HASHMARK_SHOTS_DIR=<folder> (the status bar is set
/// to 9:41 with `simctl status_bar` beforehand, and the Files shots need a few fictional notes in
/// the app's Documents folder: `simctl get_app_container <device> com.toddw.Hashmark data`).
final class AppStoreShotsUITests: XCTestCase {
    private var folder: URL!
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["HASHMARK_SHOTS_DIR"] else {
            throw XCTSkip("set TEST_RUNNER_HASHMARK_SHOTS_DIR to take the App Store screenshots")
        }
        folder = URL(fileURLWithPath: path, isDirectory: true)
        continueAfterFailure = false
    }

    private func reader(_ appearance: String, scrollTo anchor: String? = nil, waitForDiagram: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = appearance
        if let anchor { app.launchEnvironment["HASHMARK_UITEST_SCROLL"] = anchor }
        app.launch()
        let page = app.webViews["reader.page"]
        XCTAssertTrue(page.staticTexts["Tidepool"].waitForExistence(timeout: 30))
        if waitForDiagram { XCTAssertTrue(page.images["Diagram"].waitForExistence(timeout: 30), "diagram drawn") }
        return app
    }

    private func save(_ name: String) throws {
        Thread.sleep(forTimeInterval: 1.5) // scrolling and fonts settle
        let shot = XCUIScreen.main.screenshot()
        try shot.pngRepresentation.write(to: folder.appendingPathComponent("\(device)-\(name).png"))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The start of the document (with its drawn diagram further down, fully rendered).
    func testReaderLight() throws {
        _ = reader("light", waitForDiagram: true)
        try save("light")
    }

    func testReaderDark() throws {
        _ = reader("dark", waitForDiagram: true)
        try save("dark")
    }

    /// The Maths section and the Mermaid flow.
    func testMathsAndDiagram() throws {
        _ = reader("light", scrollTo: "maths", waitForDiagram: true)
        try save("math-light")
    }

    /// The outline: a sheet on iPhone, the sidebar on iPad.
    func testOutline() throws {
        let app = reader("dark", waitForDiagram: true)
        app.buttons["Outline"].tap()
        XCTAssertTrue(app.cells["Tides, heading level 2"].waitForExistence(timeout: 10))
        try save("outline-dark")
    }

    /// A clean dark reading view, the whole screen filled with the document.
    func testPrivateDark() throws {
        _ = reader("dark", scrollTo: "install", waitForDiagram: true)
        try save("private-dark")
    }

    /// The browser's view menu ▸ List, so twenty notes fill the 13-inch screen.
    private func showAsList(_ app: XCUIApplication) throws {
        // The browser remembers List: its column headers are already there.
        if app.buttons["Size"].exists || app.staticTexts["Size"].exists { return }
        let list = app.buttons["List"].firstMatch
        if !list.exists {
            let labels = ["View Options", "Icons", "View", "Display Options", "Change View"]
            guard let menu = labels.lazy.map({ app.buttons[$0].firstMatch }).first(where: { $0.exists }) else {
                let all = app.buttons.allElementsBoundByIndex.map { "\($0.identifier)|\($0.label)" }
                XCTFail("no view menu among \(all)")
                return
            }
            menu.tap()
        }
        XCTAssertTrue(list.waitForExistence(timeout: 5), "List in the view menu")
        list.tap()
    }

    /// The document browser, which opens on Hashmark's own folder in On My iPhone/iPad (where
    /// the fictional notes are put beforehand).
    func testFiles() throws {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = "light"
        app.launch()
        let note = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Trip Plan'")).firstMatch
        if device == "ipad", !note.waitForExistence(timeout: 5) {
            // The iPad browser opens on Recents, its sidebar hidden: go to On My iPad › Hashmark.
            let sidebar = app.buttons["ToggleSidebar"]
            if sidebar.waitForExistence(timeout: 10), app.buttons["Show Sidebar"].exists { sidebar.tap() }
            let onMyIPad = app.cells["On My iPad"]
            XCTAssertTrue(onMyIPad.waitForExistence(timeout: 10))
            onMyIPad.tap()
            let folder = app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Hashmark'")).firstMatch
            if folder.waitForExistence(timeout: 10) { folder.tap() } else { app.staticTexts["Hashmark"].firstMatch.tap() }
        }
        XCTAssertTrue(note.waitForExistence(timeout: 20), "the notes are listed")
        if device == "ipad" {
            try showAsList(app)
            Thread.sleep(forTimeInterval: 10) // every row's thumbnail drawn, not a mix of icons and pages
        }
        try save("files-light")
    }
}
