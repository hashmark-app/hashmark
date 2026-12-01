import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Saving right after another app changed the file works; saving over a change the window never
/// showed is still refused.
final class SaveAfterExternalChangeTests: XCTestCase {
    /// Another app writes the file, Hashmark reloads it, you type and save at once. (The file's
    /// modification date could move again after the reload with the text unchanged, and the save
    /// was refused as "changed by another application" about half the time.)
    func testSavingRightAfterAnotherAppsChange() throws {
        let (document, controller, url) = try openFile(Data("# Notes\n".utf8))
        try Data("# Notes\nFrom elsewhere.\n".utf8).write(to: url)
        XCTAssertTrue(spin(until: { controller.textView.string == "# Notes\nFrom elsewhere.\n" }))
        controller.liveReload.stop()
        // Reproduce a second timestamp update deterministically without another text event.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: url.path)
        typeAtEnd("Mine.\n", in: controller)
        XCTAssertNil(saveDocument(document))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Notes\nFrom elsewhere.\nMine.\n")
    }

    /// A change the window hasn't shown (watching stopped, so it can't reload) is never
    /// overwritten without asking.
    func testSavingOverAnUnseenChangeIsStillRefused() throws {
        let (document, controller, url) = try openFile(Data("# Notes\n".utf8))
        controller.liveReload.stop()
        spin(for: 0.05)
        try Data("# Notes\nNot shown.\n".utf8).write(to: url)
        typeAtEnd("Mine.\n", in: controller)
        XCTAssertNotNil(saveDocument(document))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Notes\nNot shown.\n")
    }
}
