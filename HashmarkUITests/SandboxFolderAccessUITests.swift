import AppKit
import XCTest

/// The App Sandbox grants a document opened from Finder (Launch Services) but not its folder.
/// A document with images beside it shows Allow Folder Access… in the status bar; choosing the
/// folder in the Open panel grants it, and the button goes away.
final class SandboxFolderAccessUITests: XCTestCase {
    private var app: XCUIApplication!
    private var folder: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        // The runner's Documents folder, outside the Debug exception for the runner's tmp folder.
        // The app can still read it (same signing team), so the launch marks it ungranted.
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        folder = documents.appendingPathComponent("sandbox-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("images"), withIntermediateDirectories: true)
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: folder.appendingPathComponent("images/dot.png"))
        try Data("# Folder access\n\n![dot](images/dot.png)\n".utf8).write(to: folder.appendingPathComponent("Note.md"))
    }

    override func tearDown() {
        app?.terminate()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    func testADocumentWithImagesAsksForItsFolder() throws {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else {
            throw XCTSkip("the runner isn't sandboxed, so this can't show what a file-only grant does")
        }
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        // Same-team signing lets the app read this runner's container, so the folder is marked
        // ungranted (Debug only) until it's chosen in the Open panel.
        app.launchEnvironment["HASHMARK_UITEST_UNGRANTED_FOLDER"] = folder.path
        app.launch()
        // The app beside this runner in the build folder, opened the way Finder opens a file.
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Hashmark.app")
        let opened = expectation(description: "Launch Services opened the note")
        NSWorkspace.shared.open([folder.appendingPathComponent("Note.md")], withApplicationAt: appURL,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            XCTAssertNil(error)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 20)
        XCTAssertTrue(app.windows["Note.md"].waitForExistence(timeout: 15) || app.windows.firstMatch.waitForExistence(timeout: 5))

        let allow = app.buttons["folderAccess"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "only the file was granted, and it shows an image beside it")
        allow.click()
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the Open panel for the folder")
        // The panel opens on the document's folder; Allow Access with nothing selected chooses it.
        let confirm = sheet.buttons["OKButton"].exists ? sheet.buttons["OKButton"] : sheet.buttons.matching(NSPredicate(format: "title == %@ OR label == %@", "Allow Access", "Allow Access")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.click()
        let gone = NSPredicate(format: "exists == false OR isHittable == false")
        expectation(for: gone, evaluatedWith: allow)
        waitForExpectations(timeout: 10)
    }
}
