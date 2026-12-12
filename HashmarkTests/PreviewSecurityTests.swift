import AppKit
import WebKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// End-to-end security tests against the real WKWebView preview.
final class PreviewSecurityTests: XCTestCase {

    private var server: RecordingHTTPServer!

    override func setUpWithError() throws {
        server = try RecordingHTTPServer()
        XCTAssertNotEqual(server.port, 0)
    }

    override func tearDown() {
        server = nil
    }

    func testImportDoesNotFetchRemoteImagesOrScripts() throws {
        let html = """
        <p>Offline article</p><img src="\(server.base)/photo"><script src="\(server.base)/script"></script>
        """
        for (ext, data) in [("html", Data(html.utf8)), ("webarchive", makeWebArchive(html: html, url: server.base))] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try data.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertTrue(try Importer.importFile(at: url).get().markdown.contains("Offline article"))
        }
        spin(for: 0.5)
        XCTAssertTrue(server.requests.isEmpty)
    }

    private func payloadMarkdown(_ b: String) -> String {
        """
        # Hostile document

        ![remote](\(b)/md-image.png)
        <img src="\(b)/html-img.png">
        <img srcset="\(b)/srcset.png 1x">
        <img src=x onerror="document.title='PWNED-onerror'">
        <script>document.title = 'PWNED-script'; new Image().src='\(b)/script-img';</script>
        <iframe src="\(b)/iframe"></iframe>
        <iframe srcdoc="<img src='\(b)/srcdoc'>"></iframe>
        <object data="\(b)/object"></object>
        <embed src="\(b)/embed">
        <link rel="stylesheet" href="\(b)/style.css">
        <link rel="prefetch" href="\(b)/prefetch">
        <style>@import '\(b)/import.css'; body { background: url(\(b)/style-bg.png) }</style>
        <div style="background-image:url(\(b)/inline-bg.png)">styled</div>
        <table background="\(b)/table-bg.png"><tr><td>t</td></tr></table>
        <video poster="\(b)/poster.png" src="\(b)/video.mp4" autoplay></video>
        <audio src="\(b)/audio.mp3" autoplay></audio>
        <input type="image" src="\(b)/input-image.png">
        <form action="\(b)/form"><input name="q" value="x" autofocus></form>
        <meta http-equiv="refresh" content="0;url=\(b)/refresh">
        <base href="\(b)/base/">
        <svg><image href="\(b)/svg-image.png"/></svg>
        <a href="\(b)/link" ping="\(b)/ping">a link</a>

        ![relative after base](relative.png)

        - [ ] task one
        """
    }

    func testSanitizedHostileDocumentMakesNoRequestsAndRunsNoScript() throws {
        let harness = PreviewHarness(allowRemoteImages: false)
        harness.load(MarkdownRenderer.render(payloadMarkdown(server.base)).html, in: self)
        spin(for: 2.0)

        XCTAssertEqual(server.requests.map(\.path), [], "Preview leaked network requests")
        let title = harness.eval("return document.title;", in: self) as? String
        XCTAssertFalse(title?.contains("PWNED") ?? true)
        let scripts = harness.eval("return document.querySelectorAll('script, iframe, object, embed, link, style:not(head style), meta[http-equiv=refresh], form, base, svg, audio, video[autoplay], video[poster], video source').length;", in: self) as? Int
        XCTAssertEqual(scripts, 0)
        XCTAssertEqual(harness.preview.webView.url?.scheme, PreviewTemplate.scheme, "Preview navigated away")
    }

    /// Bypasses the sanitizer entirely: CSP + disabled JavaScript must still hold.
    func testCSPAndDisabledJavaScriptHoldWithoutSanitizer() throws {
        let harness = PreviewHarness(allowRemoteImages: false)
        let b = server.base
        let raw = """
        <img src="\(b)/raw-img.png" onerror="document.title='PWNED-onerror'" onload="document.title='PWNED-onload'">
        <img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" onload="document.title='PWNED-data-onload'">
        <img srcset="\(b)/raw-srcset.png 1x">
        <div style="background-image:url(\(b)/raw-inline-bg.png);width:50px;height:50px">bg</div>
        <style>@import url(\(b)/raw-import.css); #bg2 { background:url(\(b)/raw-style-bg.png) } </style>
        <div id="bg2" style="width:10px;height:10px"></div>
        <link rel="stylesheet" href="\(b)/raw-style.css">
        <iframe src="\(b)/raw-iframe"></iframe>
        <iframe srcdoc="<script>parent.document.title='PWNED-srcdoc'</script><img src='\(b)/raw-srcdoc'>"></iframe>
        <object data="\(b)/raw-object"></object>
        <embed src="\(b)/raw-embed">
        <video src="\(b)/raw-video.mp4" poster="\(b)/raw-poster.png" autoplay muted></video>
        <audio src="\(b)/raw-audio.mp3" autoplay></audio>
        <svg><image href="\(b)/raw-svg-image.png"/><script>document.title='PWNED-svg'</script></svg>
        <math><mtext><img src="\(b)/raw-math.png"></mtext></math>
        <a href="javascript:document.title='PWNED-js-url'" id="jslink">js</a>
        <form id="f" action="\(b)/raw-form" method="get"><input name="q" value="1"></form>
        <details open ontoggle="document.title='PWNED-toggle'"><summary>x</summary>y</details>
        <body onload="document.title='PWNED-body'">
        """
        harness.load(raw, raw: true, in: self)
        // Script-free attempts to trigger navigation / submission from the bridge world.
        _ = harness.eval("""
            const f = document.getElementById('f'); if (f) { try { f.submit(); } catch (e) {} }
            const a = document.getElementById('jslink'); if (a) a.click();
            return true;
            """, in: self)
        spin(for: 2.5)

        XCTAssertEqual(server.requests.map(\.path), [], "CSP failed to block requests")
        let title = harness.eval("return document.title;", in: self) as? String
        XCTAssertFalse(title?.contains("PWNED") ?? true, "Page JavaScript executed: \(title ?? "")")
        XCTAssertEqual(harness.preview.webView.url?.scheme, PreviewTemplate.scheme, "Preview navigated away")
    }

    func testRemoteImagesOnlyWhenEnabledAndWithoutReferrer() throws {
        let harness = PreviewHarness(allowRemoteImages: false)
        let markdown = payloadMarkdown(server.base)
        harness.load(MarkdownRenderer.render(markdown).html, in: self)
        spin(for: 1.0)
        XCTAssertTrue(server.requests.isEmpty)

        harness.preview.allowRemoteImages = true
        harness.load(MarkdownRenderer.render(markdown).html, in: self)
        XCTAssertTrue(spin(until: { self.server.requests.count >= 2 }, timeout: 10))
        spin(for: 1.5)

        let paths = Set(server.requests.map(\.path))
        // Only the two legitimate images and the (click-to-play) video may load; nothing else.
        XCTAssertTrue(paths.isSuperset(of: ["/md-image.png", "/html-img.png"]), "\(paths)")
        XCTAssertTrue(paths.isSubset(of: ["/md-image.png", "/html-img.png", "/video.mp4"]), "Unexpected requests: \(paths)")
        for request in server.requests {
            XCTAssertNil(request.headers["referer"], "Referrer leaked: \(request.headers)")
            XCTAssertNil(request.headers["cookie"])
        }
        let title = harness.eval("return document.title;", in: self) as? String
        XCTAssertFalse(title?.contains("PWNED") ?? true)
    }

    func testLocalImagesLoadButOtherFilesAreNotServed() throws {
        let dir = try makeTempDirectory()
        try RecordingHTTPServer.png.write(to: dir.appendingPathComponent("pic.png"))
        try Data("secret".utf8).write(to: dir.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.png"),
                                                   withDestinationURL: dir.appendingPathComponent("secret.txt"))
        let harness = PreviewHarness(directory: dir)
        harness.load(MarkdownRenderer.render("![ok](pic.png) ![no](secret.txt) ![sym](link.png) ![abs](\(dir.path)/pic.png)").html, in: self)

        XCTAssertTrue(spin(until: {
            (harness.eval("return Array.from(document.images).every(i => i.complete);", in: self) as? Bool) == true
        }))
        let widths = harness.eval("return Array.from(document.images).map(i => i.naturalWidth);", in: self) as? [Int]
        XCTAssertEqual(widths, [1, 0, 0, 1], "Only real image files should be served")
    }

    func testCheckboxClickReportsToggle() throws {
        let harness = PreviewHarness()
        var toggles: [(Int, Bool)] = []
        harness.preview.onToggleTask = { toggles.append(($0, $1)) }
        harness.load(MarkdownRenderer.render("# T\n\n- [ ] one\n- [x] two\n").html, in: self)
        _ = harness.eval("document.querySelectorAll('input.task-list-item-checkbox')[0].click(); return 1;", in: self)
        _ = harness.eval("document.querySelectorAll('input.task-list-item-checkbox')[1].click(); return 1;", in: self)
        XCTAssertTrue(spin(until: { toggles.count == 2 }))
        XCTAssertEqual(toggles.map(\.0), [3, 4])
        XCTAssertEqual(toggles.map(\.1), [true, false])
    }

    func testLinkClicksNeverNavigateThePreview() throws {
        let harness = PreviewHarness()
        var actions: [LinkAction] = []
        harness.preview.linkActionHandler = { actions.append($0) }
        harness.load(MarkdownRenderer.render("[web](\(server.base)/clicked) [anchor](#target)\n\n# Target").html, in: self)
        _ = harness.eval("document.querySelector('a[href^=\"http\"]').click(); return 1;", in: self)
        _ = harness.eval("document.querySelector('a[href=\"#target\"]').click(); return 1;", in: self)
        spin(for: 1.0)
        XCTAssertEqual(server.requests.count, 0, "Link navigation reached the network inside the preview")
        XCTAssertEqual(harness.preview.webView.url?.scheme, PreviewTemplate.scheme)
        XCTAssertEqual(actions.first, .openExternally(URL(string: "\(server.base)/clicked")!))
    }

    func testPreviewResponseCarriesCSPHeader() {
        let csp = PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false)
        XCTAssertTrue(csp.contains("script-src 'none'"))
        XCTAssertTrue(csp.contains("default-src 'none'"))
        XCTAssertFalse(csp.contains("http"))
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: true).contains("https:"))
    }
}

final class SchemeHandlerAndLinkPolicyTests: XCTestCase {

    func testServableFiles() throws {
        let dir = try makeTempDirectory()
        let png = dir.appendingPathComponent("a.png")
        try RecordingHTTPServer.png.write(to: png)
        try Data("x".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("folder.png"), withIntermediateDirectories: true)

        func url(_ path: String) -> URL { URL(string: "md-preview://local" + path)! }
        XCTAssertEqual(PreviewSchemeHandler.servableFile(for: url(png.path), allowsLocalFiles: true)?.lastPathComponent, "a.png")
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url(png.path), allowsLocalFiles: false))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url(dir.path + "/notes.txt"), allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url(dir.path + "/folder.png"), allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url("/etc/passwd"), allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: URL(string: "md-preview://other" + png.path)!, allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: URL(string: "md-preview://user@local" + png.path)!, allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url(dir.path + "/a.png%00.txt"), allowsLocalFiles: true))
    }

    func testTemplateURLIsInsideDocumentDirectory() {
        let url = PreviewSchemeHandler.makeTemplateURL(directory: URL(fileURLWithPath: "/Users/me/My Docs"))
        XCTAssertEqual(url.scheme, "md-preview")
        XCTAssertEqual(url.host, "local")
        XCTAssertTrue(url.path.hasPrefix("/Users/me/My Docs/.mdr-preview-"))
        let relative = URL(string: "img/a.png", relativeTo: url)!.absoluteURL
        XCTAssertEqual(relative.path, "/Users/me/My Docs/img/a.png")
    }

    func testLinkPolicy() {
        let exists: (URL) -> Bool = { _ in true }
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "https://example.com")!, fileExists: exists),
                       .openExternally(URL(string: "https://example.com")!))
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "mailto:a@example.com")!, fileExists: exists),
                       .openExternally(URL(string: "mailto:a@example.com")!))
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "javascript:alert(1)")!, fileExists: exists), .ignore)
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "data:text/html,x")!, fileExists: exists), .ignore)
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "ftp://example.com")!, fileExists: exists), .ignore)
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "md-preview://local/Users/me/b.md")!, fileExists: exists),
                       .openDocument(URL(fileURLWithPath: "/Users/me/b.md")))
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "md-preview://local/Users/me/tool.app")!, fileExists: exists),
                       .revealInFinder(URL(fileURLWithPath: "/Users/me/tool.app")))
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "md-preview://local/missing.md")!, fileExists: { _ in false }), .ignore)
        XCTAssertEqual(LinkPolicy.action(for: URL(string: "md-preview://evil/x.md")!, fileExists: exists), .ignore)
    }
}
