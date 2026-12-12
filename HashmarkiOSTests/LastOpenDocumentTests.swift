import XCTest
@testable import HashmarkReader

/// Relaunch restore: a document that was still open and is still there is reopened; one that was
/// closed, or whose file is gone, leaves the browser showing.
final class LastOpenDocumentTests: XCTestCase {
    private var file: URL!

    override func setUpWithError() throws {
        file = FileManager.default.temporaryDirectory
            .appendingPathComponent("LastOpen-\(UUID().uuidString).md")
        try Data("# Notes\n".utf8).write(to: file)
        LastOpenDocument.forget()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: file)
        LastOpenDocument.forget()
    }

    func testStillOpenAndStillThereIsReopened() {
        LastOpenDocument.remember(file)
        XCTAssertEqual(LastOpenDocument.url(onlyWhileOpen: true)?.standardizedFileURL.path,
                       file.standardizedFileURL.path)
    }

    func testClosedShowsTheBrowser() {
        LastOpenDocument.remember(file)
        LastOpenDocument.forget()
        XCTAssertNil(LastOpenDocument.url(onlyWhileOpen: true), "closed: the browser")
        // The bookmark stays for the UI-test hook, which reopens a document even after it was closed.
        XCTAssertEqual(LastOpenDocument.url()?.standardizedFileURL.path, file.standardizedFileURL.path)
    }

    func testFileGoneShowsTheBrowser() throws {
        LastOpenDocument.remember(file)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(LastOpenDocument.url(onlyWhileOpen: true), "gone: the browser")
        XCTAssertNil(LastOpenDocument.url())
    }

    func testNothingRememberedShowsTheBrowser() {
        XCTAssertNil(LastOpenDocument.url(onlyWhileOpen: true))
    }
}
