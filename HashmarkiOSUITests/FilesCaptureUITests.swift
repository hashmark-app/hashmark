import XCTest

/// Opens the real Files app on On My iPhone / Hashmark and saves what Files shows: the
/// thumbnails in light and dark, then a note's Quick Look preview. Ends in light.
/// The notes are the Tidepool sample, already in that folder. Screenshots go to the
/// simulator's shared app group so the host can copy them to build/ios-ql/.
final class FilesCaptureUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        addTeardownBlock { XCUIDevice.shared.appearance = .light }
    }

    func testCaptureFilesThumbnailsAndQuickLook() throws {
        // The Tidepool notes live on the iPhone 15 Pro Max, in On My iPhone / Hashmark.
        let name = UIDevice.current.name
        try XCTSkipUnless(name.contains("Pro Max"), "Files capture runs on the seeded iPhone 15 Pro Max, not \(name)")
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.launch()

        if files.tabBars.buttons["Browse"].waitForExistence(timeout: 8) {
            files.tabBars.buttons["Browse"].tap()
        }
        let sidebar = files.cells["DOC.sidebar.item.On My iPhone"]
        if sidebar.waitForExistence(timeout: 6) { sidebar.tap() }
        let folder = files.cells.matching(NSPredicate(format: "identifier == 'Hashmark, Container'")).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 12), "On My iPhone / Hashmark")
        folder.tap()

        let tidepool = files.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'Tidepool'")).firstMatch
        XCTAssertTrue(tidepool.waitForExistence(timeout: 15), "Tidepool note in the folder")
        let plain = files.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'Plain Note'")).firstMatch
        XCTAssertTrue(plain.waitForExistence(timeout: 8), "a .txt file sits beside the notes")
        // Give Files a moment to ask the thumbnail extension before the shot.
        sleep(4)
        XCUIDevice.shared.appearance = .light
        sleep(2)
        save(files.screenshot(), name: "files-light")

        XCUIDevice.shared.appearance = .dark
        sleep(3)
        save(files.screenshot(), name: "files-dark")

        // Quick Look: Files' long-press menu ▸ Quick Look (a tap opens the note in Hashmark,
        // the default app for .md). On iOS 17 Files shows .md in its own text viewer here.
        XCUIDevice.shared.appearance = .light
        sleep(2)
        try quickLook(tidepool, in: files)
        save(files.screenshot(), name: "quicklook-light")
        XCUIDevice.shared.appearance = .dark
        sleep(3)
        save(files.screenshot(), name: "quicklook-dark")
        XCUIDevice.shared.appearance = .light
        closeQuickLook(files)
    }

    private func quickLook(_ cell: XCUIElement, in files: XCUIApplication) throws {
        cell.press(forDuration: 1.2)
        let item = files.buttons["Quick Look"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 8), "Quick Look in the context menu")
        item.tap()
        sleep(5)
    }

    private func closeQuickLook(_ files: XCUIApplication) {
        let done = files.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() } else { files.swipeDown() }
        sleep(2)
    }

    private func save(_ screenshot: XCUIScreenshot, name: String) {
        let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.apple.FileProvider.LocalStorage")
        let url = (group ?? FileManager.default.temporaryDirectory).appendingPathComponent("hashmark-\(name).png")
        try? screenshot.pngRepresentation.write(to: url)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
