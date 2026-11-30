import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class VideoRenderingTests: XCTestCase {

    private func html(_ markdown: String) -> String { MarkdownRenderer.render(markdown).html }

    func testImageSyntaxWithVideoURLBecomesPlayer() {
        let out = html("![demo](https://example.com/clip.mp4)")
        XCTAssertTrue(out.contains(#"<video src="https://example.com/clip.mp4" controls preload="metadata" playsinline></video>"#), out)
        XCTAssertFalse(out.contains("<img"), out)
    }

    func testBareURLOnItsOwnLineBecomesPlayerLikeGitHub() {
        for ext in ["mp4", "mov", "m4v", "webm", "MOV"] {
            let out = html("Intro\n\nhttps://example.com/a/clip.\(ext)\n\nOutro")
            XCTAssertTrue(out.contains("<video src=\"https://example.com/a/clip.\(ext)\""), out)
        }
        XCTAssertTrue(html("<https://example.com/clip.mp4>").contains("<video"))
        XCTAssertTrue(html("https://cdn.example.com/v/clip.mp4?token=abc&x=1").contains(#"<video src="https://cdn.example.com/v/clip.mp4?token=abc&amp;x=1""#))
    }

    func testOrdinaryLinksToVideosStayLinks() {
        XCTAssertFalse(html("[watch this](https://example.com/clip.mp4)").contains("<video"))
        XCTAssertFalse(html("see https://example.com/clip.mp4 for details").contains("<video"))
        XCTAssertTrue(html("![pic](https://example.com/pic.png)").contains("<img"))
        XCTAssertFalse(html("![pic](https://example.com/pic.gif)").contains("<video"), "GIFs stay images")
    }

    func testRawVideoTagIsRebuiltSafely() {
        let out = html(#"<video src="https://example.com/a.webm" autoplay poster="https://evil.example/p.png" onplay="alert(1)" loop muted width="9999" crossorigin="use-credentials"></video>"#)
        XCTAssertTrue(out.contains(#"<video src="https://example.com/a.webm" controls preload="metadata" playsinline loop muted></video>"#), out)
        for bad in ["autoplay", "poster", "onplay", "crossorigin", "9999"] { XCTAssertFalse(out.contains(bad), "\(bad) in \(out)") }

        let source = html(#"<video controls><source src="https://example.com/b.mp4" type="video/mp4">Fallback</video>"#)
        XCTAssertTrue(source.contains(#"<video src="https://example.com/b.mp4""#), source)
        XCTAssertFalse(source.contains("<source"), source)
    }

    func testUnsafeVideoSourcesAreDropped() {
        for src in ["javascript:alert(1)//x.mp4", "file:///tmp/clip.mp4", "//evil.example/clip.mp4x",
                    "data:video/mp4;base64,AAAA", "md-preview://local/tmp/clip.mp4", "https://example.com/page.html"] {
            XCTAssertFalse(html("<video src=\"\(src)\"></video>").contains("<video"), src)
            XCTAssertFalse(html("![v](\(src))").contains("<video"), src)
        }
    }

    func testVideoMarkupEscapesURL() {
        let out = HTMLSanitizer.videoMarkup("https://example.com/a\"onx=1.mp4")
        XCTAssertTrue(out.contains(#"<video src="https://example.com/a&quot;onx=1.mp4" controls"#), out)
        XCTAssertTrue(out.contains(#"href="https://example.com/a&quot;onx=1.mp4""#), out)
    }

    func testRelativeVideoBecomesLocalPlayer() {
        for src in ["clip.mp4", "assets/clip.mov", "../clip.webm", "assets/my%20clip.m4v"] {
            let out = html("![v](\(src))")
            XCTAssertTrue(out.contains("mdr-video mdr-video-local"), out)
            XCTAssertTrue(out.contains("<video src=\"\(src)\" controls preload=\"metadata\" playsinline></video>"), out)
        }
        XCTAssertTrue(html(#"<video src="assets/a.mp4" autoplay></video>"#).contains(#"<video src="assets/a.mp4" controls preload="metadata" playsinline></video>"#))
        XCTAssertFalse(html("![v](clip.mp4.png)").contains("<video"))
        XCTAssertFalse(html("![v](#clip.mp4)").contains("<video"))
    }

    func testCSPGatesMedia() {
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false).contains("media-src md-preview:;"))
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: true).contains("media-src md-preview: https: http:"))
        XCTAssertTrue(PreviewTemplate.html(allowRemoteImages: false).contains(#"<body class="mdr-remote-off">"#))
        XCTAssertTrue(PreviewTemplate.html(allowRemoteImages: true).contains("<body>"))
    }
}

/// Real WKWebView + real MP4 served over HTTP.
final class VideoPlaybackTests: XCTestCase {

    private var server: RecordingHTTPServer!

    override func setUpWithError() throws {
        server = try RecordingHTTPServer()
        let movie = try makeTempDirectory().appendingPathComponent("clip.mp4")
        try TestMovie.make(at: movie)
        server.files["/clip.mp4"] = (try Data(contentsOf: movie), "video/mp4")
    }

    func testRemoteVideoBlockedByDefault() throws {
        let harness = PreviewHarness(allowRemoteImages: false)
        harness.load(MarkdownRenderer.render("# Video\n\n\(server.base)/clip.mp4\n").html, in: self)
        spin(for: 1.5)
        XCTAssertEqual(server.requests.count, 0, "Video must not load while remote media is off")
        let state = harness.eval("""
            const v = document.querySelector('video');
            const caption = document.querySelector('.mdr-video-caption');
            return [getComputedStyle(v).display, getComputedStyle(caption).display, caption.innerText];
            """, in: self) as? [Any]
        XCTAssertEqual(state?[0] as? String, "none")
        XCTAssertEqual(state?[1] as? String, "block")
        XCTAssertTrue((state?[2] as? String ?? "").contains("Load Remote Images & Video"))
    }

    func testRemoteVideoLoadsWhenEnabledWithoutAutoplayOrReferrer() throws {
        let harness = PreviewHarness(allowRemoteImages: true)
        harness.load(MarkdownRenderer.render("![clip](\(server.base)/clip.mp4)").html, in: self)

        var info: [String: Any] = [:]
        let loaded = spin(until: {
            info = (harness.eval("""
                const v = document.querySelector('video');
                return { ready: v.readyState, w: v.videoWidth, h: v.videoHeight, paused: v.paused,
                         controls: v.controls, error: v.error ? v.error.code : 0 };
                """, in: self) as? [String: Any]) ?? [:]
            return (info["ready"] as? Int ?? 0) >= 1
        }, timeout: 20)
        XCTAssertTrue(loaded, "Video metadata never loaded: \(info), requests: \(server.requests.map(\.path))")
        XCTAssertEqual(info["w"] as? Int, 64)
        XCTAssertEqual(info["h"] as? Int, 48)
        XCTAssertEqual(info["controls"] as? Bool, true)
        XCTAssertEqual(info["paused"] as? Bool, true, "Videos never autoplay")
        XCTAssertFalse(server.requests.isEmpty)
        for request in server.requests {
            XCTAssertEqual(request.path, "/clip.mp4")
            XCTAssertNil(request.headers["referer"], "Referrer leaked")
            XCTAssertNil(request.headers["cookie"])
        }

        // Still not playing after a while: nothing in the page can start playback.
        spin(for: 1.0)
        let paused = harness.eval("return document.querySelector('video').paused;", in: self) as? Bool
        XCTAssertEqual(paused, true)
    }
}
