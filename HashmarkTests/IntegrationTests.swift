import AppKit
import CoreSpotlight
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Services, Spotlight and Shortcuts. The handlers are tested directly; the service's
/// registration is the Info.plist entry the system menu reads.
final class IntegrationTests: XCTestCase {
    func testDocumentIndexUsesTheRendererAndTheWordCount() {
        let markdown = "# Tidepool\n\nA **small** library. See [the page](https://example.com)."
        XCTAssertEqual(DocumentIndex.title(of: markdown, fileName: "notes.md"), "Tidepool")
        XCTAssertEqual(DocumentIndex.title(of: "no heading", fileName: "notes.md"), "notes")
        XCTAssertEqual(DocumentIndex.outline(markdown).map(\.title), ["Tidepool"])
        XCTAssertEqual(DocumentIndex.statistics(markdown).words, TextStatistics.countWords(markdown))
        XCTAssertTrue(DocumentIndex.htmlFragment(markdown).contains("<h1"))
        XCTAssertFalse(DocumentIndex.htmlFragment(markdown).contains("<script"))
    }

    /// Spotlight's title for a large file renders only its start, and still finds the heading.
    func testTitleRendersOnlyTheStartOfALargeDocument() {
        let filler = String(repeating: "Some words in a paragraph.\n\n", count: 400_000) // ~11 MB
        XCTAssertEqual(DocumentIndex.title(of: "Intro text.\n\n## Tides\n\n" + filler, fileName: "big.md"), "Tides")
        XCTAssertEqual(DocumentIndex.title(of: filler + "# Late\n", fileName: "big.md"), "big", "only the start is read")
        XCTAssertEqual(DocumentIndex.start(of: "# Short\n").count, 8)
        let clock = ContinuousClock()
        let elapsed = clock.measure { _ = DocumentIndex.title(of: filler, fileName: "big.md") }
        XCTAssertLessThan(elapsed, .milliseconds(500), "the title of a 10 MB file is cheap")
    }

    func testSpotlightContentStopsAtTheByteCap() {
        let long = String(repeating: "é", count: DocumentIndex.spotlightByteLimit)
        let capped = DocumentIndex.spotlightContent(long + "more")
        XCTAssertLessThanOrEqual(Data(capped.utf8).count, DocumentIndex.spotlightByteLimit)
        XCTAssertFalse(capped.contains("\u{FFFD}"))
        XCTAssertEqual(DocumentIndex.spotlightContent("short"), "short")
    }

    /// The status bar offers folder access only for a document that points at files beside it.
    func testLocalFileReferencesAreRecognized() {
        for markdown in ["![](images/a.png)", "[notes](notes.md)", "![x]( ../shared/b.jpg)", "<img src=\"a.png\">", "[x](<two words.md>)"] {
            XCTAssertTrue(SandboxAccess.referencesLocalFiles(markdown), markdown)
        }
        for markdown in ["[web](https://example.com)", "[top](#install)", "[mail](mailto:a@example.com)",
                         "![x](data:image/png;base64,AA)", "[abs](/etc/hosts)", "no links at all", "<img src=\"https://x/y.png\">"] {
            XCTAssertFalse(SandboxAccess.referencesLocalFiles(markdown), markdown)
        }
    }

    /// Looking for a bookmark walks up to the root and stops there ("/" has no parent).
    func testLookingForAFolderGrantEndsAtTheRoot() throws {
        let start = Date()
        _ = SandboxAccess.begin(URL(fileURLWithPath: "/"))
        _ = SandboxAccess.begin(URL(fileURLWithPath: "/no/such/folder/file.md"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        XCTAssertTrue(SandboxAccess.canAccessFolder(try makeTempDirectory()), "the app's own temp folder")
    }

    /// A file opened once is bookmarked. A later read uses that bookmark, and an image saved
    /// beside the file is inside the folder bookmark (the sandbox grant for related files).
    func testARememberedFileAndItsSiblingImageStayReadable() throws {
        let dir = try makeTempDirectory()
        let file = dir.appendingPathComponent("Note.md")
        try "# Note\n".write(to: file, atomically: true, encoding: .utf8)
        SandboxAccess.remember(file)
        XCTAssertTrue(SandboxAccess.begin(file))
        XCTAssertEqual(try String(contentsOf: file), "# Note\n")
        let pasted = try MediaImporter.save(Data([0x89, 0x50, 0x4e, 0x47]), fileExtension: "png", documentDirectory: dir, date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(pasted.hasPrefix("images/"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(pasted).path))
    }

    func testNewNoteFromSelectionOpensAnUntitledDocument() throws {
        let opened = NSDocumentController.shared.documents.count
        let selection = NSPasteboard(name: .init(UUID().uuidString))
        defer { selection.releaseGlobally() }
        selection.clearContents()
        selection.setString("<h1>From a selection</h1><p>Hello.</p>", forType: .html)
        var error: NSString?
        let delegate = try XCTUnwrap(NSApp.delegate as? AppDelegate)
        delegate.newMarkdownNoteFromSelection(selection, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertTrue(spin(until: { NSDocumentController.shared.documents.count > opened }))
        let document = try XCTUnwrap(NSDocumentController.shared.documents.last as? MarkdownDocument)
        XCTAssertNil(document.fileURL, "a note from a selection is untitled")
        XCTAssertTrue(document.textForTesting.contains("# From a selection"))
        XCTAssertTrue(document.isDocumentEdited, "closing asks to save the note instead of dropping it")
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    func testServiceHandlerRejectsAnEmptyPasteboard() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("hashmark-service-test"))
        pasteboard.clearContents()
        var message: NSString?
        let delegate = NSApp.delegate as! AppDelegate
        delegate.newMarkdownNoteFromSelection(pasteboard, userData: "", error: &message)
        XCTAssertEqual(message as String?, "The selection has no text.")
    }

    func testServiceIsRegisteredInTheAppInfoPlist() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let services = try XCTUnwrap(info["NSServices"] as? [[String: Any]])
        XCTAssertEqual(services.count, 3)
        let plain = ["public.utf8-plain-text", "NSStringPboardType"]
        let rich = ["public.html", "public.rtf"] + plain
        for (message, title, types) in [
            ("newMarkdownNoteFromSelection", "New Markdown Note from Selection", rich),
            ("copyAsRichText", "Copy as Rich Text", plain),
            ("convertToMarkdown", "Convert to Markdown", rich)
        ] {
            let service = try XCTUnwrap(services.first { $0["NSMessage"] as? String == message })
            XCTAssertEqual((service["NSMenuItem"] as? [String: String])?["default"], title)
            XCTAssertEqual(service["NSPortName"] as? String, "Hashmark")
            XCTAssertEqual(service["NSSendTypes"] as? [String], types)
            XCTAssertNotNil(service["NSRequiredContext"])
            XCTAssertEqual(service["NSReturnTypes"] as? [String], message == "convertToMarkdown" ? ["public.utf8-plain-text"] : nil)
            XCTAssertTrue((NSApp.delegate as AnyObject).responds(to: NSSelectorFromString(message + ":userData:error:")))
        }
        let activities = try XCTUnwrap(info["NSUserActivityTypes"] as? [String])
        XCTAssertTrue(activities.contains(DocumentSpotlight.activityType))
    }

    /// Without a services provider the system has nothing to call, and the menu item does nothing.
    func testTheAppDelegateProvidesTheService() {
        XCTAssertTrue((NSApp.servicesProvider as AnyObject?) === (NSApp.delegate as AnyObject?))
    }

    func testContinueUserActivityNamesTheFile() {
        let url = URL(fileURLWithPath: "/tmp/hashmark-spotlight.md")
        let activity = DocumentSpotlight.activity(for: url, title: "Tidepool")
        XCTAssertEqual(activity.activityType, DocumentSpotlight.activityType)
        XCTAssertEqual(DocumentSpotlight.url(from: activity)?.path, url.path)
        XCTAssertTrue(activity.isEligibleForSearch)
        let other = NSUserActivity(activityType: "com.example.other")
        XCTAssertNil(DocumentSpotlight.url(from: other))
    }

    /// An unchanged file is sent to Spotlight once per session; a changed one again.
    func testAnUnchangedFileIsIndexedOnce() throws {
        let file = try makeTempDirectory().appendingPathComponent("Indexed.md")
        try Data("# Indexed\n".utf8).write(to: file)
        func index() -> Bool { DocumentSpotlight.queue.sync { DocumentSpotlight.index(url: file, markdown: "# Indexed\n") } }
        XCTAssertTrue(index())
        XCTAssertFalse(index(), "the same file, unchanged")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file.path)
        XCTAssertTrue(index(), "changed on disk")
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [file.path]) { _ in }
    }

    /// Clicking one of Hashmark's items in Spotlight continues a CSSearchableItemActionType
    /// activity named by the item's identifier, which is the file's path.
    func testASpotlightResultOpensItsFile() {
        let url = URL(fileURLWithPath: "/tmp/hashmark-index.md")
        let item = DocumentSpotlight.item(url: url, markdown: "# Tidepool")
        let click = NSUserActivity(activityType: CSSearchableItemActionType)
        click.userInfo = [CSSearchableItemActivityIdentifier: item.uniqueIdentifier]
        XCTAssertEqual(DocumentSpotlight.url(from: click)?.path, url.path)
        click.userInfo = [CSSearchableItemActivityIdentifier: "not-a-path"]
        XCTAssertNil(DocumentSpotlight.url(from: click))
    }

    func testSpotlightItemUsesTheHeadingAndCapsTheText() {
        let url = URL(fileURLWithPath: "/tmp/hashmark-index.md")
        let markdown = "# Tidepool\n\n" + String(repeating: "word ", count: 40_000)
        let item = DocumentSpotlight.item(url: url, markdown: markdown)
        XCTAssertEqual(item.uniqueIdentifier, url.path)
        XCTAssertEqual(item.domainIdentifier, DocumentSpotlight.domainIdentifier)
        XCTAssertEqual(item.attributeSet.title, "Tidepool")
        XCTAssertLessThanOrEqual(Data((item.attributeSet.textContent ?? "").utf8).count, DocumentIndex.spotlightByteLimit)
    }

    func testRenderMarkdownIntentReturnsSanitizedHTML() async throws {
        let intent = RenderMarkdownIntent()
        intent.markdown = "# Hello\n\n<script>alert(1)</script>"
        let result = try await intent.perform()
        let html = try XCTUnwrap(result.value)
        XCTAssertTrue(html.contains("Hello"))
        XCTAssertFalse(html.contains("<script"))
    }

    func testGetOutlineIntentListsHeadings() async throws {
        let intent = GetOutlineIntent()
        intent.markdown = "# One\n\n## Two\n"
        let result = try await intent.perform()
        XCTAssertEqual(try XCTUnwrap(result.value), "One\n  Two")
    }

    func testGetWordCountIntentMatchesTheStatusBar() async throws {
        let markdown = "one two [three](https://example.com)"
        let intent = GetWordCountIntent()
        intent.markdown = markdown
        let result = try await intent.perform()
        XCTAssertEqual(try XCTUnwrap(result.value), TextStatistics.countWords(markdown))
    }

    func testOpenInHashmarkOpensTheFileAndReportsAFailure() async throws {
        let file = try makeTempDirectory().appendingPathComponent("Shortcut.md")
        try Data("# From Shortcuts\n".utf8).write(to: file)
        try await OpenInHashmarkIntent.open(file)
        let opened = await MainActor.run {
            NSDocumentController.shared.documents.first { $0.fileURL?.resolvingSymlinksInPath() == file.resolvingSymlinksInPath() }
        }
        XCTAssertNotNil(opened)
        await MainActor.run { opened?.close() }

        let missing = file.deletingLastPathComponent().appendingPathComponent("missing.md")
        do {
            try await OpenInHashmarkIntent.open(missing)
            XCTFail("a missing file is reported to Shortcuts")
        } catch {}
    }

    func testIntentTitlesAreTheCatalogKeys() {
        XCTAssertEqual(RenderMarkdownIntent.title.key, "Render Markdown to HTML")
        XCTAssertEqual(GetOutlineIntent.title.key, "Get Outline")
        XCTAssertEqual(GetWordCountIntent.title.key, "Get Word Count")
        XCTAssertEqual(OpenInHashmarkIntent.title.key, "Open in Hashmark")
    }
}
