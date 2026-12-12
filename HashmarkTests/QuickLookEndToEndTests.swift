import AppKit
import WebKit
import XCTest
@testable import HashmarkCore
@testable import Hashmark

/// Quick Look end to end, headless: the HTML the Finder extension returns for an Almanac file is
/// loaded into a real WKWebView and checked and photographed there. Nothing opens a window on
/// screen (the web views live in off-screen windows) and nothing touches the real app group: the
/// Show Front Matter setting lives in a throwaway suite handed to the same call
/// PreviewProvider.providePreview makes (QuickLookHTML.preview(forFileAt:settings:)).
///
/// PNGs land in the sandbox container's temp folder (hashmark-pr3-shots); CI uploads them.
final class QuickLookEndToEndTests: XCTestCase {

    private static let suiteName = "com.toddw.Hashmark.tests.quicklook-e2e"
    private var defaults: UserDefaults!
    private var settings: SharedSettings!
    private var memoryFile: URL!
    private var h1File: URL!
    private var windows: [NSWindow] = []
    private var waiters: [LoadWaiter] = []

    static let shotsFolder = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-pr3-shots", isDirectory: true)

    private static let memoryFrontMatter = """
    title: Hashmark shows front matter as a table
    kind: project
    tags: [hashmark, design]
    agent: claude-desktop
    source: conv_01JF8Q
    last_source: run_8fa3
    created: 2026-12-09T14:02:00-08:00
    updated: 2026-12-11T12:05:00-08:00
    confidence: high
    links: [projects/almanac.md]
    supersedes: mem_01JF8QOLD1
    custom_key: kept
    id: mem_01JF8QFULL
    schema: 1
    """

    private static let memoryBody = """

    Almanac keeps what an agent learned as plain Markdown, one file per memory.

    ## Why it matters

    - Quick Look shows the file the way Hashmark does.
    - The table is compact: five primary rows, the rest behind **More**.

    > Space bar in Finder, and the note is readable at a glance.
    """

    override func setUpWithError() throws {
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        settings = SharedSettings(defaults: defaults)
        let dir = try makeTempDirectory().appendingPathComponent("memory", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memoryFile = dir.appendingPathComponent("mem_01JF8QFULL.md")
        try ("---\n" + Self.memoryFrontMatter + "\n---\n" + Self.memoryBody + "\n").write(to: memoryFile, atomically: true, encoding: .utf8)
        h1File = dir.appendingPathComponent("mem_with_h1.md")
        try ("---\n" + Self.memoryFrontMatter + "\n---\n# A heading the author wrote\n" + Self.memoryBody + "\n")
            .write(to: h1File, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: Self.shotsFolder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
        defaults?.removePersistentDomain(forName: Self.suiteName)
    }

    // MARK: Helpers

    private func loadQuickLook(_ file: URL, showFrontMatter: Bool, dark: Bool) throws -> WKWebView {
        settings.showFrontMatter = showFrontMatter
        // The extension's own entry point: read the file, decode it, render with the setting.
        let preview = try QuickLookHTML.preview(forFileAt: file, settings: settings)
        XCTAssertEqual(preview.title, file.lastPathComponent)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false   // as in Quick Look
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 860, height: 640), configuration: config)
        let window = host(web, dark: dark)
        windows.append(window)
        let delegate = LoadWaiter()
        web.navigationDelegate = delegate
        waiters.append(delegate)
        web.loadHTMLString(preview.html, baseURL: nil)
        XCTAssertTrue(spin(until: { delegate.finished }, timeout: 20), "the preview never finished loading")
        spin(for: 0.4)
        return web
    }

    private func host(_ web: NSView, dark: Bool) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: web.frame.width, height: web.frame.height),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = web
        window.orderFront(nil)   // off screen, at -4000,-4000
        return window
    }

    private func js(_ web: WKWebView, _ script: String) throws -> [String: Any] {
        var result: Any?
        var failure: Error?
        var done = false
        web.evaluateJavaScript(script) { value, error in result = value; failure = error; done = true }
        XCTAssertTrue(spin(until: { done }, timeout: 15), "script timed out")
        if let failure { throw failure }
        let text = try XCTUnwrap(result as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private static let stateScript = """
    JSON.stringify((function () {
      var more = document.querySelector('details.mdr-fm-more');
      var firstMoreKey = more ? more.querySelector('th') : null;
      var summary = more ? more.querySelector('summary') : null;
      var primary = document.querySelector('table.mdr-fm');
      return {
        dark: matchMedia('(prefers-color-scheme: dark)').matches,
        h1: Array.prototype.map.call(document.querySelectorAll('h1'), function (h) { return h.textContent; }),
        tableCount: document.querySelectorAll('table.mdr-fm').length,
        primaryKeys: primary && !primary.closest('details') ? Array.prototype.map.call(primary.querySelectorAll('th'), function (t) { return t.textContent; }) : [],
        hasMore: !!more,
        moreOpen: more ? more.open : null,
        summaryText: summary ? summary.textContent : null,
        moreKeys: more ? Array.prototype.map.call(more.querySelectorAll('th'), function (t) { return t.textContent; }) : [],
        moreKeyHeight: firstMoreKey ? firstMoreKey.getBoundingClientRect().height : 0,
        chips: document.querySelectorAll('.mdr-fm-chip').length,
        times: document.querySelectorAll('table.mdr-fm time').length,
        background: getComputedStyle(document.body).backgroundColor,
        text: getComputedStyle(document.body).color
      };
    })())
    """

    private func state(_ web: WKWebView) throws -> [String: Any] { try js(web, Self.stateScript) }

    private func png(_ web: WKWebView, named name: String) throws {
        var image: NSImage?
        var done = false
        web.takeSnapshot(with: nil) { snapshot, _ in image = snapshot; done = true }
        XCTAssertTrue(spin(until: { done }, timeout: 15), "snapshot timed out: \(name)")
        let rep = try XCTUnwrap(image.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation ?? Data()) }, "no snapshot image: \(name)")
        // A real photograph of the page, not a blank frame: more than a handful of distinct colors.
        var colors = Set<UInt32>()
        let step = max(1, rep.pixelsWide / 120)
        for x in stride(from: 0, to: rep.pixelsWide, by: step) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                colors.insert(UInt32(c.redComponent * 255) << 16 | UInt32(c.greenComponent * 255) << 8 | UInt32(c.blueComponent * 255))
            }
        }
        XCTAssertGreaterThan(colors.count, 8, "\(name) looks blank (\(colors.count) colors)")
        let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try data.write(to: Self.shotsFolder.appendingPathComponent(name + ".png"))
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func strings(_ value: Any?) -> [String] { (value as? [String]) ?? [] }

    // MARK: Quick Look: Show Front Matter off, on, and More

    func testFrontMatterOffByDefaultShowsOnlyTheBody() throws {
        XCTAssertFalse(settings.showFrontMatter, "Show Front Matter is off by default")
        for dark in [false, true] {
            let web = try loadQuickLook(memoryFile, showFrontMatter: settings.showFrontMatter, dark: dark)
            let s = try state(web)
            XCTAssertEqual(s["dark"] as? Bool, dark)
            XCTAssertEqual(s["tableCount"] as? Int, 0, "no front matter table when the setting is off")
            XCTAssertEqual(s["hasMore"] as? Bool, false)
            XCTAssertEqual(strings(s["h1"]), [], "the title is not promoted while front matter is hidden")
            XCTAssertEqual(s["chips"] as? Int, 0)
            try png(web, named: "quicklook-front-matter-off-" + (dark ? "dark" : "light"))
        }
    }

    func testFrontMatterOnShowsTitlePrimaryRowsAndACollapsedMore() throws {
        for dark in [false, true] {
            let web = try loadQuickLook(memoryFile, showFrontMatter: true, dark: dark)
            let s = try state(web)
            XCTAssertEqual(s["dark"] as? Bool, dark, "the page follows the system appearance")
            XCTAssertEqual(strings(s["h1"]), ["Hashmark shows front matter as a table"], "the title becomes the H1")
            XCTAssertEqual(strings(s["primaryKeys"]), ["kind", "tags", "agent", "updated", "confidence"])
            XCTAssertEqual(s["hasMore"] as? Bool, true)
            XCTAssertEqual(s["summaryText"] as? String, "More")
            XCTAssertEqual(s["moreOpen"] as? Bool, false, "More is collapsed by default")
            XCTAssertEqual(try XCTUnwrap(s["moreKeyHeight"] as? Double), 0, accuracy: 0.01, "collapsed rows take no space")
            XCTAssertEqual(strings(s["moreKeys"]), ["source", "last_source", "created", "links", "supersedes", "custom_key", "id", "schema"])
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(s["chips"] as? Int), 3, "tags and links are chips")
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(s["times"] as? Int), 1, "dates are <time> elements")
            try png(web, named: "quicklook-front-matter-on-more-collapsed-" + (dark ? "dark" : "light"))
        }
    }

    func testMoreExpandsWhenClicked() throws {
        for dark in [false, true] {
            let web = try loadQuickLook(memoryFile, showFrontMatter: true, dark: dark)
            XCTAssertEqual(try state(web)["moreOpen"] as? Bool, false)
            // A click on the summary, as the user's: WebKit's own disclosure behavior toggles it.
            _ = try js(web, "document.querySelector('details.mdr-fm-more > summary').click(); JSON.stringify({})")
            spin(for: 0.4)
            let s = try state(web)
            XCTAssertEqual(s["moreOpen"] as? Bool, true, "a click opens More")
            XCTAssertGreaterThan(try XCTUnwrap(s["moreKeyHeight"] as? Double), 4, "the rest of the rows are on screen")
            XCTAssertEqual(strings(s["primaryKeys"]), ["kind", "tags", "agent", "updated", "confidence"], "primary rows stay")
            try png(web, named: "quicklook-front-matter-on-more-expanded-" + (dark ? "dark" : "light"))
            _ = try js(web, "document.querySelector('details.mdr-fm-more > summary').click(); JSON.stringify({})")
            spin(for: 0.3)
            XCTAssertEqual(try state(web)["moreOpen"] as? Bool, false, "and a second click closes it")
        }
    }

    func testSettingChangeIsPickedUpOnTheNextPreview() throws {
        let off = try state(try loadQuickLook(memoryFile, showFrontMatter: false, dark: false))
        XCTAssertEqual(off["tableCount"] as? Int, 0)
        let on = try state(try loadQuickLook(memoryFile, showFrontMatter: true, dark: false))
        XCTAssertGreaterThan(try XCTUnwrap(on["tableCount"] as? Int), 0)
        let offAgain = try state(try loadQuickLook(memoryFile, showFrontMatter: false, dark: false))
        XCTAssertEqual(offAgain["tableCount"] as? Int, 0)
    }

    func testTitleIsNotPromotedWhenTheBodyHasItsOwnH1() throws {
        let web = try loadQuickLook(h1File, showFrontMatter: true, dark: false)
        let s = try state(web)
        XCTAssertEqual(strings(s["h1"]), ["A heading the author wrote"], "one H1: the author's")
        XCTAssertTrue(strings(s["moreKeys"]).contains("title"), "the title row stays, behind More")
        try png(web, named: "quicklook-front-matter-on-body-h1-light")
    }

    // MARK: The app's own front matter view, four themes, light and dark

    func testAppFrontMatterViewInFourThemesLightAndDark() throws {
        let markdown = try String(contentsOf: memoryFile, encoding: .utf8)
        let rendered = MarkdownRenderer.render(markdown, options: RenderOptions(showFrontMatter: true), fileURL: memoryFile)
        var backgrounds: [String: String] = [:]
        for theme in ["github", "academic", "typewriter", "solarized"] {
            for dark in [false, true] {
                let harness = PreviewHarness(directory: memoryFile.deletingLastPathComponent())
                harness.preview.themeCSS = PreviewThemes.theme(id: theme).css
                harness.window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                harness.window.setContentSize(NSSize(width: 860, height: 640))
                harness.load(rendered.html, in: self)
                spin(for: 0.5)
                let web = harness.preview.webView
                let s = try state(web)
                XCTAssertEqual(s["dark"] as? Bool, dark, "\(theme) \(dark)")
                XCTAssertEqual(strings(s["primaryKeys"]), ["kind", "tags", "agent", "updated", "confidence"], theme)
                XCTAssertEqual(s["moreOpen"] as? Bool, false, theme)
                XCTAssertEqual(strings(s["h1"]).first, "Hashmark shows front matter as a table", theme)
                backgrounds[theme + (dark ? "-dark" : "-light")] = s["background"] as? String
                try png(web, named: "app-front-matter-\(theme)-" + (dark ? "dark" : "light"))
                harness.window.orderOut(nil)
            }
        }
        for theme in ["github", "academic", "typewriter", "solarized"] {
            XCTAssertNotEqual(backgrounds[theme + "-light"], backgrounds[theme + "-dark"], "\(theme): dark differs from light")
        }
    }
}

private final class LoadWaiter: NSObject, WKNavigationDelegate {
    var finished = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished = true }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finished = true }
}
