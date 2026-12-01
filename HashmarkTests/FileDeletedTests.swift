import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// A file deleted while open: its text stays, the window says so without a sheet, and only
/// Save (or a yes when closing) brings the file back.
final class FileDeletedTests: XCTestCase {
    private func savedState(_ controller: DocumentWindowController) -> String {
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.accessibilityIdentifier() == "savedState" { return field }
            for subview in view.subviews { if let found = find(subview) { return found } }
            return nil
        }
        return controller.window.flatMap { $0.contentView.flatMap(find) }?.stringValue ?? ""
    }

    func testDeletedFileKeepsItsTextAndSaveRecreatesIt() throws {
        let (document, controller, url) = try openFile(Data("# Notes\n\nKeep me.\n".utf8))
        try FileManager.default.removeItem(at: url)
        XCTAssertNotNil(saveDocument(document, .autosaveInPlaceOperation), "also protected during the grace period")
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }, timeout: 5), "noticed")
        XCTAssertTrue(savedState(controller).hasPrefix("Deleted from disk"), savedState(controller))
        XCTAssertNil(controller.window?.attachedSheet, "no sheet")
        XCTAssertEqual(controller.textView.string, "# Notes\n\nKeep me.\n")
        XCTAssertTrue(document.isDocumentEdited)
        XCTAssertNotNil(saveDocument(document, .autosaveInPlaceOperation))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "autosave doesn't recreate it")

        document.save(nil) // the File ▸ Save action
        XCTAssertTrue(spin(until: { !document.isDeletedFromDisk }))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Notes\n\nKeep me.\n", "Save recreates it")
        XCTAssertFalse(document.isDeletedFromDisk)
        XCTAssertEqual(savedState(controller), "Saved")
    }

    func testCoordinatedDeletionKeepsTheWindowAndItsEdits() throws {
        let (document, controller, url) = try openFile(Data("draft\n".utf8))
        NSDocumentController.shared.addDocument(document)
        typeAtEnd("unsaved\n", in: controller)
        let finished = expectation(description: "coordinated deletion")
        DispatchQueue.global().async {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { coordinated in
                do { try FileManager.default.removeItem(at: coordinated) }
                catch { XCTFail("Coordinated removal failed: \(error)") }
            }
            XCTAssertNil(error)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }))
        XCTAssertEqual(controller.window?.isVisible, true)
        XCTAssertEqual(controller.textView.string, "draft\nunsaved\n")
        XCTAssertNil(saveDocument(document))
        XCTAssertEqual(try Data(contentsOf: url), Data("draft\nunsaved\n".utf8))
    }

    /// Closing asks: Cancel keeps it open (no file), Save recreates the file and closes.
    func testClosingADeletedFileAsks() throws {
        let (document, controller, url) = try openFile(Data("# Notes\n".utf8))
        typeAtEnd("Unsaved line.\n", in: controller)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }, timeout: 5))
        document.closeResolver = { .cancel }
        XCTAssertEqual(canClose(document), false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        document.closeResolver = { .save }
        XCTAssertEqual(canClose(document), true)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Notes\nUnsaved line.\n")
    }

    /// Deleted and written again at once (how many tools save) is an ordinary change.
    func testDeleteThenRecreateIsJustAChange() throws {
        let (document, controller, url) = try openFile(Data("one\n".utf8))
        try FileManager.default.removeItem(at: url)
        try Data("two\n".utf8).write(to: url)
        XCTAssertTrue(spin(until: { controller.textView.string == "two\n" }, timeout: 5))
        spin(for: LiveReloadController.goneGrace + 0.2)
        XCTAssertFalse(document.isDeletedFromDisk)
    }

    /// Recreated by another app after it was noticed gone: back to normal, its text loaded.
    func testDeletedFileCreatedAgainElsewhereComesBack() throws {
        let (document, controller, url) = try openFile(Data("old\n".utf8))
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }, timeout: 5))
        try Data("old\n".utf8).write(to: url)
        XCTAssertTrue(spin(until: { !document.isDeletedFromDisk }, timeout: 5))
        XCTAssertFalse(document.isDocumentEdited, "same text as on disk")
        XCTAssertEqual(savedState(controller), "Saved")
    }

    func testRecreatedFileReloadsWhenOnlyDeletionMarkedItEdited() throws {
        let (document, controller, url) = try openFile(Data("one\n".utf8))
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }))
        try Data("two\n".utf8).write(to: url)
        XCTAssertTrue(spin(until: { controller.textView.string == "two\n" }))
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertNil(controller.window?.attachedSheet)
    }

    func testRecreationConflictsWithUnsavedLocalEdits() throws {
        let (document, controller, url) = try openFile(Data("start\n".utf8))
        typeAtEnd("mine\n", in: controller)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(spin(until: { document.isDeletedFromDisk }))
        var offered: String?
        controller.liveReload.conflictResolver = { disk in offered = disk; return .keepMine }
        try Data("external\n".utf8).write(to: url)
        XCTAssertTrue(spin(until: { offered == "external\n" }))
        XCTAssertEqual(controller.textView.string, "start\nmine\n")
        XCTAssertEqual(try Data(contentsOf: url), Data("external\n".utf8))
        XCTAssertTrue(document.isDocumentEdited)
        XCTAssertFalse(document.isDeletedFromDisk)
    }

    /// Moved into a Trash folder counts as deleted, not as somewhere to follow: by a plain move,
    /// and by Finder's coordinated Move to Trash (NSDocument would follow that one). A folder
    /// named .Trash in the test's own folder: the real Trash is never touched.
    func testMovedToTheTrashCountsAsDeleted() throws {
        let folder = try makeTempDirectory()
        let trash = folder.appendingPathComponent(".Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)

        let (moved, _, movedURL) = try openFile(Data("# Gone\n".utf8), name: "A.md", in: folder)
        try FileManager.default.moveItem(at: movedURL, to: trash.appendingPathComponent("A.md"))
        XCTAssertTrue(spin(until: { moved.isDeletedFromDisk }, timeout: 5), "plain move")
        XCTAssertEqual(moved.fileURL?.standardizedFileURL, movedURL.standardizedFileURL, "stays where it was, to be saved there")

        let (finder, _, finderURL) = try openFile(Data("# Gone\n".utf8), name: "B.md", in: folder)
        let target = trash.appendingPathComponent("B.md")
        try FileManager.default.moveItem(at: finderURL, to: target)
        finder.presentedItemDidMove(to: target) // what file coordination tells the document
        XCTAssertTrue(spin(until: { finder.isDeletedFromDisk }, timeout: 5), "Finder's Move to Trash")
        XCTAssertEqual(finder.fileURL?.standardizedFileURL, finderURL.standardizedFileURL)
    }
}
