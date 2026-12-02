import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class StatisticsAndSectionTests: XCTestCase {

    func testWordCountAndReadingTime() {
        XCTAssertEqual(DocumentStatistics.compute("").words, 0)
        XCTAssertEqual(DocumentStatistics.compute("").summary, "0 words")
        XCTAssertEqual(DocumentStatistics.compute("# Hello *world*\n\n- [ ] one task").words, 4)
        XCTAssertEqual(DocumentStatistics.countWords("See [the docs](https://example.com/a/b/c \"Title\") now"), 4)
        let long = DocumentStatistics.compute(Array(repeating: "word", count: 500).joined(separator: " "))
        XCTAssertEqual(long.words, 500)
        XCTAssertEqual(long.readingMinutes, 3)
        XCTAssertEqual(long.summary, "500 words · 3 min read")
        XCTAssertEqual(DocumentStatistics.compute("one").summary, "1 word · 1 min read")
    }

    private let doc = "# A\na text\n## A1\na1\n# B\nb text\n# C\nc text"

    private var headings: [OutlineHeading] { MarkdownRenderer.render(doc).headings }

    private func apply(_ edit: (range: NSRange, replacement: String)?, to text: String) -> String {
        guard let edit else { return text }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testSectionRangesIncludeSubsections() {
        let ns = doc as NSString
        let a = SectionMover.sectionRange(of: headings[0], headings: headings, in: ns)
        XCTAssertEqual(ns.substring(with: a), "# A\na text\n## A1\na1\n")
        XCTAssertEqual(headings.map(\.title), ["A", "A1", "B", "C"])
        let c = SectionMover.sectionRange(of: headings[3], headings: headings, in: ns)
        XCTAssertEqual(ns.substring(with: c), "# C\nc text")
    }

    func testMoveSectionUpAndDown() {
        let h = headings
        XCTAssertEqual(h.count, 4)
        XCTAssertEqual(apply(SectionMover.moveSection(h[2], before: h[0], headings: h, in: doc), to: doc),
                       "# B\nb text\n# A\na text\n## A1\na1\n# C\nc text")
        XCTAssertEqual(apply(SectionMover.moveSection(h[0], before: h[3], headings: h, in: doc), to: doc),
                       "# B\nb text\n# A\na text\n## A1\na1\n# C\nc text")
        XCTAssertEqual(apply(SectionMover.moveSection(h[0], before: nil, headings: h, in: doc), to: doc),
                       "# B\nb text\n# C\nc text\n# A\na text\n## A1\na1\n")
        XCTAssertEqual(apply(SectionMover.moveSection(h[3], before: h[0], headings: h, in: doc), to: doc),
                       "# C\nc text\n# A\na text\n## A1\na1\n# B\nb text")
        XCTAssertNil(SectionMover.moveSection(h[0], before: h[1], headings: h, in: doc), "Can't drop into itself")
        XCTAssertNil(SectionMover.moveSection(h[0], before: h[2], headings: h, in: doc), "Dropping right after itself is a no-op")
    }
}

final class MediaImporterTests: XCTestCase {

    func testTables() {
        XCTAssertEqual(MediaImporter.tableMarkdown([["Name", "Qty"], ["Apple", "3"], ["Pipe|y", "10"]]),
                       "| Name    | Qty |\n| ------- | --- |\n| Apple   | 3   |\n| Pipe\\|y | 10  |\n")
        XCTAssertEqual(MediaImporter.parseCSV("a,b\n\"x, y\",\"he said \"\"hi\"\"\"\n1,\"multi\nline\"\n"),
                       [["a", "b"], ["x, y", "he said \"hi\""], ["1", "multi\nline"]])
        XCTAssertEqual(MediaImporter.spreadsheetRows("A\tB\n1\t2\n"), [["A", "B"], ["1", "2"]])
        XCTAssertNil(MediaImporter.spreadsheetRows("just\ttabs"))
        XCTAssertNil(MediaImporter.spreadsheetRows("a\tb\nc\n"))
        XCTAssertNil(MediaImporter.spreadsheetRows("plain\ntext\n"))
    }

    func testPathsAndLinks() {
        let dir = URL(fileURLWithPath: "/tmp/notes")
        XCTAssertEqual(MediaImporter.relativePath(of: URL(fileURLWithPath: "/tmp/notes/img/a.png"), in: dir), "img/a.png")
        XCTAssertNil(MediaImporter.relativePath(of: URL(fileURLWithPath: "/tmp/notes2/a.png"), in: dir))
        XCTAssertEqual(MediaImporter.linkPath(to: URL(fileURLWithPath: "/tmp/other/x.md"), from: dir), "../other/x.md")
        XCTAssertEqual(MediaImporter.imageMarkdown(path: "images/my shot (1).png", alt: "a [b]"),
                       "![a \\[b\\]](images/my%20shot%20%281%29.png)")
        XCTAssertEqual(MediaImporter.linkURL(from: " https://example.com/x?y=1 "), "https://example.com/x?y=1")
        XCTAssertNil(MediaImporter.linkURL(from: "javascript:alert(1)"))
        XCTAssertNil(MediaImporter.linkURL(from: "not a url"))
        XCTAssertEqual(MediaImporter.kind(of: URL(fileURLWithPath: "/a/b.MOV")), .video)
        XCTAssertEqual(MediaImporter.kind(of: URL(fileURLWithPath: "/a/b.gif")), .image)
        XCTAssertEqual(MediaImporter.kind(of: URL(fileURLWithPath: "/a/b.csv")), .csv)
        XCTAssertEqual(MediaImporter.kind(of: URL(fileURLWithPath: "/a/b.zip")), .other)
    }

    func testPlaceCopiesOutsideFilesAndReferencesInsideOnes() throws {
        let dir = try makeTempDirectory()
        let outside = try makeTempDirectory().appendingPathComponent("shot.png")
        try RecordingHTTPServer.png.write(to: outside)
        XCTAssertEqual(try MediaImporter.place(outside, documentDirectory: dir), "images/shot.png")
        XCTAssertEqual(try MediaImporter.place(outside, documentDirectory: dir), "images/shot-2.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("images/shot-2.png").path))
        let inside = dir.appendingPathComponent("images/shot.png")
        XCTAssertEqual(try MediaImporter.place(inside, documentDirectory: dir), "images/shot.png")
        let movie = try makeTempDirectory().appendingPathComponent("clip.mov")
        try Data([0]).write(to: movie)
        XCTAssertEqual(try MediaImporter.place(movie, documentDirectory: dir), "videos/clip.mov")
        let saved = try MediaImporter.save(RecordingHTTPServer.png, fileExtension: "png", documentDirectory: dir,
                                           date: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(saved.hasPrefix("images/image-19"), saved)
    }
}

/// The editor in a real window, driven through its own pasteboard handling.
final class EditorPasteTests: XCTestCase, MarkdownTextViewHost {
    private var window: NSWindow!
    private var textView: MarkdownTextView!
    var documentDirectoryURL: URL?
    private var toggled: [(Int, Bool)] = []

    func saveDocumentForMedia(then: @escaping () -> Void) {}
    func toggleTask(line: Int, checked: Bool) { toggled.append((line, checked)) }

    override func setUp() {
        let (scroll, view) = MarkdownTextView.makeScrollable(font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 700, height: 500), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = scroll
        textView = view
        textView.host = self
        window.makeFirstResponder(textView)
    }

    override func tearDown() { window.orderOut(nil) }

    private func pasteboard(_ write: (NSPasteboard) -> Void) -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("mdr-test-\(UUID().uuidString)"))
        pb.clearContents()
        write(pb)
        addTeardownBlock { pb.releaseGlobally() }
        return pb
    }

    func testPastingURLOntoSelectionMakesLink() {
        textView.string = "Read the docs today"
        textView.setSelectedRange(NSRange(location: 5, length: 8))
        let pb = pasteboard { $0.setString("https://example.com/docs", forType: .string) }
        XCTAssertTrue(textView.pasteSpecial(from: pb))
        XCTAssertEqual(textView.string, "Read [the docs](https://example.com/docs) today")
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertFalse(textView.pasteSpecial(from: pb), "Without a selection a URL pastes as text")
    }

    func testPastingSpreadsheetRangeMakesTable() {
        textView.string = "Intro"
        textView.setSelectedRange(NSRange(location: 5, length: 0))
        let pb = pasteboard { $0.setString("Name\tScore\nAda\t10\n", forType: .string) }
        XCTAssertTrue(textView.pasteSpecial(from: pb))
        XCTAssertEqual(textView.string, "Intro\n\n| Name | Score |\n| ---- | ----- |\n| Ada  | 10    |\n")
    }

    func testPastingScreenshotSavesImageNextToDocument() throws {
        let dir = try makeTempDirectory()
        documentDirectoryURL = dir
        textView.string = ""
        let pb = pasteboard { $0.setData(RecordingHTTPServer.png, forType: .png) }
        XCTAssertTrue(textView.pasteSpecial(from: pb))
        XCTAssertTrue(textView.string.hasPrefix("![image](images/image-"), textView.string)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("images").path)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("images/" + files[0])), RecordingHTTPServer.png)
    }

    func testPastingFilesAndCSV() throws {
        let dir = try makeTempDirectory()
        documentDirectoryURL = dir
        let source = try makeTempDirectory()
        let png = source.appendingPathComponent("photo.png"), csv = source.appendingPathComponent("data.csv")
        try RecordingHTTPServer.png.write(to: png)
        try Data("a,b\n1,2\n".utf8).write(to: csv)
        textView.string = ""
        let pb = pasteboard { $0.writeObjects([png as NSURL, csv as NSURL]) }
        XCTAssertTrue(textView.pasteSpecial(from: pb))
        XCTAssertEqual(textView.string, "![photo](images/photo.png)\n\n| a   | b   |\n| --- | --- |\n| 1   | 2   |\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("images/photo.png").path))
    }

    func testPlainTextPasteIsUntouched() {
        let pb = pasteboard { $0.setString("just some text", forType: .string) }
        XCTAssertFalse(textView.pasteSpecial(from: pb))
    }

    func testFocusParagraphBlock() {
        textView.string = "one\ntwo\n\nthree\nfour\n\nfive"
        let ns = textView.string as NSString
        XCTAssertEqual(ns.substring(with: textView.paragraphBlock(around: NSRange(location: 10, length: 0))), "three\nfour\n")
        XCTAssertEqual(ns.substring(with: textView.paragraphBlock(around: NSRange(location: 0, length: 0))), "one\ntwo\n")
        XCTAssertEqual(ns.substring(with: textView.paragraphBlock(around: NSRange(location: ns.length, length: 0))), "five")
    }

    // MARK: Live mode

    private func liveStyle(_ text: String, caret: Int?) -> NSTextStorage {
        textView.string = text
        let storage = textView.textStorage!
        let styler = LiveStyler(bodyFont: .systemFont(ofSize: 15), monoFont: .monospacedSystemFont(ofSize: 13, weight: .regular))
        storage.beginEditing()
        styler.style(storage, in: NSRange(location: 0, length: storage.length),
                     reveal: caret.map { NSRange(location: $0, length: 0) }, codeBlocks: CodeBlockIndex())
        storage.endEditing()
        return storage
    }

    private func hiddenText(_ storage: NSTextStorage) -> String {
        var out = ""
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            if attrs[.mdrHidden] != nil || attrs[.mdrDecoration] != nil { out += (storage.string as NSString).substring(with: range) }
        }
        return out
    }

    func testLiveModeHidesSyntaxExceptOnCaretLine() {
        let text = "# Title\nSome **bold** and [link](https://x.y) and `code`\n- [x] done\n- item\n"
        let hiddenAll = hiddenText(liveStyle(text, caret: nil))
        XCTAssertEqual(hiddenAll, "# ****[](https://x.y)``- [x]-")
        let storage = liveStyle(text, caret: 9) // caret on line 2
        XCTAssertEqual(hiddenText(storage), "# - [x]-", "line 2's syntax is shown while editing it")
        let titleFont = storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        XCTAssertGreaterThan(titleFont?.pointSize ?? 0, 20)
        XCTAssertEqual(textView.string, text, "Live mode never changes the text")
    }

    func testLiveCheckboxDecorationCarriesItsLine() {
        let storage = liveStyle("Intro\n\n- [ ] task\n", caret: nil)
        let decoration = storage.attribute(.mdrDecoration, at: 7, effectiveRange: nil) as? LiveDecoration
        XCTAssertEqual(decoration?.kind, .checkbox(checked: false, line: 3))
    }

    func testLiveModeCodeBlocksAreLiteral() {
        textView.string = "```\n# not heading **x**\n```\n"
        let storage = textView.textStorage!
        let styler = LiveStyler(bodyFont: .systemFont(ofSize: 15), monoFont: .monospacedSystemFont(ofSize: 13, weight: .regular))
        styler.style(storage, in: NSRange(location: 0, length: storage.length), reveal: nil,
                     codeBlocks: CodeBlockIndex(ranges: [NSRange(location: 0, length: storage.length)]))
        XCTAssertEqual(hiddenText(storage), "")
    }

    /// Hidden markup becomes null glyphs in Live mode; outside it, glyphs are AppKit's own.
    func testHiddenMarkupGlyphsOnlyInLiveMode() {
        let highlighter = MarkdownHighlighter(font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        textView.textStorage?.delegate = highlighter
        highlighter.live = LiveStyler(bodyFont: .systemFont(ofSize: 15), monoFont: .monospacedSystemFont(ofSize: 13, weight: .regular))
        let layoutManager = textView.layoutManager as! LiveLayoutManager
        layoutManager.isLive = true
        textView.string = "Intro **bold** end\n"
        highlighter.highlightAll(textView.textStorage!)
        layoutManager.ensureLayout(for: textView.textContainer!)
        let star = layoutManager.glyphIndexForCharacter(at: 6)
        XCTAssertEqual(layoutManager.propertyForGlyph(at: star), .null, "** hidden in Live mode")
        XCTAssertNotEqual(layoutManager.propertyForGlyph(at: layoutManager.glyphIndexForCharacter(at: 8)), .null, "text shown")

        layoutManager.isLive = false
        layoutManager.invalidateGlyphs(forCharacterRange: NSRange(location: 0, length: textView.string.utf16.count), changeInLength: 0, actualCharacterRange: nil)
        layoutManager.ensureLayout(for: textView.textContainer!)
        XCTAssertNotEqual(layoutManager.propertyForGlyph(at: layoutManager.glyphIndexForCharacter(at: 6)), .null, "outside Live mode, AppKit's glyphs")
    }

    func testLiveCheckboxClickTogglesTask() {
        let highlighter = MarkdownHighlighter(font: .monospacedSystemFont(ofSize: 13, weight: .regular))
        textView.textStorage?.delegate = highlighter
        highlighter.live = LiveStyler(bodyFont: .systemFont(ofSize: 15), monoFont: .monospacedSystemFont(ofSize: 13, weight: .regular))
        let layoutManager = textView.layoutManager as! LiveLayoutManager
        layoutManager.isLive = true
        textView.string = "Intro\n\n- [ ] task\n"
        highlighter.highlightAll(textView.textStorage!)
        layoutManager.ensureLayout(for: textView.textContainer!)
        guard let rect = layoutManager.decorationRect(atCharacter: 7) else { return XCTFail("no checkbox") }
        let point = NSPoint(x: rect.midX + textView.textContainerOrigin.x, y: rect.midY + textView.textContainerOrigin.y)
        XCTAssertEqual(textView.liveCheckbox(at: point)?.line, 3)
        XCTAssertEqual(textView.liveCheckbox(at: point)?.checked, false)
        XCTAssertNil(textView.liveCheckbox(at: NSPoint(x: point.x + 200, y: point.y)))
    }
}

final class QuickOpenAndThemeTests: XCTestCase {

    func testFuzzyScore() {
        XCTAssertNil(QuickOpenIndex.score("xyz", "README.md"))
        XCTAssertNotNil(QuickOpenIndex.score("rdm", "README.md"))
        XCTAssertGreaterThan(QuickOpenIndex.score("read", "README.md")!, QuickOpenIndex.score("read", "my-notes-about-reading.md")!)
    }

    func testScanAndSearch() throws {
        let root = try makeTempDirectory()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub/node_modules"), withIntermediateDirectories: true)
        try "# One\nHello world\n".write(to: root.appendingPathComponent("one.md"), atomically: true, encoding: .utf8)
        try "Nothing\nworld peace\n".write(to: root.appendingPathComponent("sub/two.markdown"), atomically: true, encoding: .utf8)
        try "world".write(to: root.appendingPathComponent("sub/node_modules/skip.md"), atomically: true, encoding: .utf8)
        try "world".write(to: root.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        let files = QuickOpenIndex.markdownFiles(in: [root])
        XCTAssertEqual(Set(files.map(\.lastPathComponent)), ["one.md", "two.markdown"])
        let hits = QuickOpenIndex.search("WORLD", in: files)
        XCTAssertEqual(Set(hits.map { "\($0.url.lastPathComponent):\($0.line)" }), ["one.md:2", "two.markdown:2"])
        XCTAssertEqual(hits.first { $0.url.lastPathComponent == "two.markdown" }?.snippet, "world peace")
    }

    func testThemes() {
        XCTAssertEqual(PreviewThemes.theme(id: "academic").name, "Academic")
        XCTAssertEqual(PreviewThemes.theme(id: "nope").id, "github")
        XCTAssertEqual(PreviewThemes.embeddable("a{} </style><script>x</script>"), "a{} \\3c /style>\\3c script>x\\3c /script>")
        let html = PreviewTemplate.html(allowRemoteImages: false, themeCSS: "body{color:red}</style><script>alert(1)</script>")
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("body{color:red}"))
    }
}

final class LegacyMigrationTests: XCTestCase {
    func testSettingsAndThemesCarryOverOnce() throws {
        let suite = "hashmark-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(16.0, forKey: "EditorFontSize") // already set in the new app: kept

        let support = try makeTempDirectory()
        let oldThemes = support.appendingPathComponent("Markdown Reader/Themes")
        try FileManager.default.createDirectory(at: oldThemes, withIntermediateDirectories: true)
        try "body{}".write(to: oldThemes.appendingPathComponent("Mine.css"), atomically: true, encoding: .utf8)
        let newThemes = support.appendingPathComponent("Hashmark/Themes")

        LegacyMigration.run(defaults: defaults, legacySettings: ["VimMode": true, "AllowRemoteImages": true, "EditorFontSize": 20.0],
                            applicationSupport: support, themesFolder: newThemes)
        XCTAssertTrue(defaults.bool(forKey: "VimMode"))
        XCTAssertTrue(defaults.bool(forKey: "AllowRemoteImages"))
        XCTAssertEqual(defaults.double(forKey: "EditorFontSize"), 16)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newThemes.appendingPathComponent("Mine.css").path))

        defaults.set(false, forKey: "VimMode")
        LegacyMigration.run(defaults: defaults, legacySettings: ["VimMode": true], applicationSupport: support, themesFolder: newThemes)
        XCTAssertFalse(defaults.bool(forKey: "VimMode"), "Migration runs only once")
    }
}

final class PolishTests: XCTestCase {
    func testReviewAskedOnceAfterTenDays() {
        let suite = "hashmark-review-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let day: TimeInterval = 86_400
        for i in 0..<9 { XCTAssertFalse(ReviewPrompt.recordUse(today: Date(timeIntervalSince1970: Double(i) * day), defaults: defaults)) }
        XCTAssertFalse(ReviewPrompt.recordUse(today: Date(timeIntervalSince1970: 8 * day + 100), defaults: defaults), "same day twice")
        XCTAssertTrue(ReviewPrompt.recordUse(today: Date(timeIntervalSince1970: 9 * day), defaults: defaults))
        XCTAssertFalse(ReviewPrompt.recordUse(today: Date(timeIntervalSince1970: 10 * day), defaults: defaults), "only once")
    }

    /// Reading time reads like a person would say it, at the unit boundaries; past a day the
    /// status bar shows only the word count and the tooltip has the full time.
    func testReadingTimeBoundaries() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 59, locale: en), "59 min")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 60, locale: en), "1 hr")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 100, locale: en), "1 hr, 40 min")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 180, locale: en), "3 hr")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 1439, locale: en), "23 hr, 59 min")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 1440, locale: en), "1 day")
        XCTAssertEqual(DocumentStatistics.readingTimeText(minutes: 6000, locale: en), "4 days, 4 hr")
        XCTAssertNil(DocumentStatistics.readingTimeText(minutes: 0, locale: en))

        func stats(_ minutes: Int) -> DocumentStatistics {
            DocumentStatistics(words: minutes * DocumentStatistics.wordsPerMinute, characters: 10, readingMinutes: minutes)
        }
        XCTAssertTrue(stats(59).summary.hasSuffix(" · 59 min read"))
        XCTAssertTrue(stats(60).summary.hasSuffix(" · 1 hr read"))
        XCTAssertTrue(stats(1439).summary.hasSuffix(" · 23 hr, 59 min read"))
        XCTAssertEqual(stats(1440).summary, "331,200 words", "a day or more: word count only")
        XCTAssertTrue(stats(1440).detail(locale: en).hasSuffix("Reading time: 1 day (at 230 words a minute)"))
        XCTAssertTrue(stats(1439).detail(locale: en).contains("Reading time: 23 hr, 59 min"))
        // The tooltip groups its counts in the locale it's given.
        let counts = DocumentStatistics(words: 1_234, characters: 5_678, readingMinutes: 5)
        XCTAssertTrue(counts.detail(locale: Locale(identifier: "de_DE")).contains("1.234"), counts.detail(locale: Locale(identifier: "de_DE")))
        XCTAssertTrue(counts.detail(locale: Locale(identifier: "de_DE")).contains("5.678"))
    }

    /// The 10 MB audit document (1,407,030 words): 6,118 minutes, shown as days and hours.
    func testReadingTimeOfTheTenMegabyteAuditDocument() throws {
        // scripts/make-audit-doc.py, run at build time into the test bundle (project.yml).
        let out = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "audit-10mb", withExtension: "md"))
        let stats = DocumentStatistics.compute(try String(contentsOf: out, encoding: .utf8))
        XCTAssertEqual(stats.words, 1_407_030)
        XCTAssertEqual(stats.readingMinutes, 6_118)
        XCTAssertEqual(stats.summary, "1,407,030 words", "no '6118 min read' in the status bar")
        XCTAssertTrue(stats.detail(locale: Locale(identifier: "en_US")).hasSuffix("Reading time: 4 days, 6 hr (at 230 words a minute)"))
    }

    func testWordGoalSummary() {
        let stats = DocumentStatistics(words: 250, characters: 1000, readingMinutes: 2)
        XCTAssertEqual(stats.summary(goal: 1000), "250 / 1,000 words (25%) · 2 min read")
        XCTAssertEqual(DocumentStatistics(words: 1200, characters: 1, readingMinutes: 6).summary(goal: 1000),
                       "1,200 / 1,000 words (120% ✓) · 6 min read")
    }

    func testFolderOpenerPrefersReadme() throws {
        let dir = try makeTempDirectory()
        try "x".write(to: dir.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        XCTAssertEqual(FolderOpener.preferredDocument(in: dir)?.lastPathComponent, "README.md")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("README.md"))
        XCTAssertEqual(FolderOpener.preferredDocument(in: dir)?.lastPathComponent, "a.md")
    }

    func testCommandPaletteListsMenuCommands() {
        let commands = CommandPaletteController.availableCommands()
        let titles = Set(commands.map(\.title))
        XCTAssertTrue(titles.contains("Open Quickly…"), "\(titles)")
        XCTAssertTrue(titles.contains("New"))
        XCTAssertEqual(CommandPaletteController.shortcut(of: NSMenuItem(title: "x", action: nil, keyEquivalent: "o")), "⌘O")
    }
}

final class RichPasteTests: XCTestCase {
    func testHTMLToMarkdown() {
        let html = """
        <meta charset="utf-8"><h2>Title <em>here</em></h2><p>Some <b>bold</b>, <i>italic</i> and <a href="https://example.com/a b">a link</a>.
        Also <code>x*y</code> and <a href="javascript:alert(1)">bad</a>.</p>
        <ul><li>One</li><li>Two<ul><li>Nested</li></ul></li></ul><ol start="3"><li>Three</li></ol>
        <blockquote><p>Quoted</p></blockquote><pre><code class="language-swift">let a = 1
        let b = 2</code></pre><table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></table>
        <p><span style="font-weight: 700">styled</span> <img src="https://example.com/i.png" alt="pic"><script>alert(1)</script></p>
        """
        XCTAssertTrue(HTMLToMarkdown.isRich(html))
        let md = HTMLToMarkdown.convert(html) ?? ""
        let expected = """
        ## Title _here_

        Some **bold**, _italic_ and [a link](https://example.com/a%20b). Also `x*y` and bad.

        - One
        - Two
          - Nested

        3. Three

        > Quoted

        ```swift
        let a = 1
        let b = 2
        ```

        | A   | B   |
        | --- | --- |
        | 1   | 2   |

        **styled** ![pic](https://example.com/i.png)
        """
        XCTAssertEqual(md, expected)
        XCTAssertFalse(md.contains("alert"))
    }

    func testCodeEditorHTMLIsNotConverted() {
        XCTAssertFalse(HTMLToMarkdown.isRich(#"<div style="color:#000"><span style="color:#00f">let</span> x = 1</div>"#))
    }

    func testRTFToMarkdown() throws {
        let body = NSFont.systemFont(ofSize: 12)
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(string: "Big Heading\n", attributes: [.font: NSFont.systemFont(ofSize: 24)]))
        text.append(NSAttributedString(string: "Plain and ", attributes: [.font: body]))
        text.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
        text.append(NSAttributedString(string: " and ", attributes: [.font: body]))
        text.append(NSAttributedString(string: "linked", attributes: [.font: body, .link: URL(string: "https://example.com")!]))
        text.append(NSAttributedString(string: ".\nSecond paragraph.", attributes: [.font: body]))
        let data = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        XCTAssertEqual(HTMLToMarkdown.convert(rtf: data), "# Big Heading\n\nPlain and **bold** and [linked](https://example.com).\n\nSecond paragraph.")

        let code = NSAttributedString(string: "let x = 1\nlet y = 2", attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .bold)])
        let codeData = try code.data(from: NSRange(location: 0, length: code.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        XCTAssertNil(HTMLToMarkdown.convert(rtf: codeData), "code copied from an IDE pastes as plain text")
    }
}
