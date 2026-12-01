import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// A file renamed or moved while open stays open, and the document follows it.
final class FileMovedTests: XCTestCase {
    func testRenamedOrMovedFileStaysOpenAndTheTitleFollows() throws {
        let folder = try makeTempDirectory()
        let (document, controller, url) = try openFile(Data("# Draft\n".utf8), name: "Draft.md", in: folder)
        let renamed = folder.appendingPathComponent("Final.md")
        try FileManager.default.moveItem(at: url, to: renamed)
        XCTAssertTrue(spin(until: { document.fileURL?.standardizedFileURL == renamed.standardizedFileURL }, timeout: 5), "renamed")
        XCTAssertEqual(controller.window?.title, "Final.md")
        XCTAssertFalse(document.isDeletedFromDisk)
        XCTAssertFalse(document.isDocumentEdited)

        let subfolder = folder.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let moved = subfolder.appendingPathComponent("Final.md")
        try FileManager.default.moveItem(at: renamed, to: moved)
        XCTAssertTrue(spin(until: { document.fileURL?.standardizedFileURL == moved.standardizedFileURL }, timeout: 5), "moved")
        XCTAssertEqual(controller.window?.title, "Final.md")

        // Still watched where it is now, and saved there.
        try Data("# Draft\nFrom elsewhere.\n".utf8).write(to: moved)
        XCTAssertTrue(spin(until: { controller.textView.string == "# Draft\nFrom elsewhere.\n" }, timeout: 5), "watched at the new place")
        typeAtEnd("More.\n", in: controller)
        XCTAssertNil(saveDocument(document))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "# Draft\nFrom elsewhere.\nMore.\n", "saved where the file is now")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: renamed.path))
    }
    func testSaveFollowsAMoveBeforeTheWatcherFires() throws {
        let (document, controller, url) = try openFile(Data("draft\n".utf8))
        typeAtEnd("unsaved\n", in: controller)
        let moved = url.deletingLastPathComponent().appendingPathComponent("renamed.md")
        try FileManager.default.moveItem(at: url, to: moved)
        XCTAssertNil(saveDocument(document))
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), "draft\nunsaved\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testReusedMoveDestinationNeverBecomesTheDocument() throws {
        let (document, controller, url) = try openFile(Data("mine\n".utf8))
        let other = url.deletingLastPathComponent().appendingPathComponent("other.md")
        try FileManager.default.moveItem(at: url, to: other)
        spin(for: LiveReloadController.goneGrace / 3)
        try Data("unrelated\n".utf8).write(to: other, options: .atomic)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }))
        XCTAssertEqual(controller.textView.string, "mine\n")
        XCTAssertNil(saveDocument(document))
        XCTAssertEqual(try Data(contentsOf: url), Data("mine\n".utf8))
        XCTAssertEqual(try Data(contentsOf: other), Data("unrelated\n".utf8))
    }

    func testRenameAndExternalEditDuringGraceBothReachTheDocument() throws {
        let (document, controller, url) = try openFile(Data("old\n".utf8))
        let moved = url.deletingLastPathComponent().appendingPathComponent("renamed.md")
        try FileManager.default.moveItem(at: url, to: moved)
        try Data("changed\n".utf8).write(to: moved)
        XCTAssertTrue(spin(until: { controller.textView.string == "changed\n" }))
        XCTAssertEqual(document.fileURL?.standardizedFileURL, moved.standardizedFileURL)
    }
}
