import XCTest
@testable import Hashmark
@testable import HashmarkCore

final class SupportTests: XCTestCase {
    func testConstants() {
        XCTAssertEqual(Support.email, "todd@shipyard.media")
        XCTAssertEqual(Support.repository.absoluteString, "https://github.com/shipyard-media/hashmark")
    }

    func testDiagnosticsContainOnlyVersionsAndModel() {
        let text = Support.diagnostics(appVersion: "1.0 (1)", macOS: "27.2.1 (26B131)", model: "Mac14,15")
        XCTAssertEqual(text, "Hashmark 1.0 (1)\nmacOS 27.2.1 (26B131)\nMac model: Mac14,15")
        let live = Support.diagnostics()
        XCTAssertEqual(live.components(separatedBy: "\n").count, 3)
        XCTAssertFalse(live.contains("/Users/"), "no paths")
        XCTAssertFalse(Support.macModel.isEmpty)
    }

    func testFeedbackEmailIsPrefilledAndEncoded() throws {
        let url = try XCTUnwrap(Support.mailURL(subject: "Hi & bye", body: "a+b c\nd", to: "x@example.com"))
        XCTAssertEqual(url.scheme, "mailto")
        XCTAssertTrue(url.absoluteString.hasPrefix("mailto:x@example.com?subject=Hi%20%26%20bye&body=a%2Bb%20c%0Ad"), url.absoluteString)
        let feedback = try XCTUnwrap(Support.feedbackURL?.absoluteString)
        XCTAssertTrue(feedback.hasPrefix("mailto:todd@shipyard.media?subject=Hashmark%20feedback"))
        XCTAssertTrue(feedback.contains("Mac%20model"))
    }

    func testIssueURL() throws {
        let url = try XCTUnwrap(Support.issueURL(diagnostics: "Hashmark 1.0", crashReportRevealed: true))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/shipyard-media/hashmark/issues/new?body="))
        let body = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value ?? ""
        XCTAssertTrue(body.contains("Hashmark 1.0"))
        XCTAssertTrue(body.contains("Crash report"))
    }

    func testLatestCrashReport() throws {
        let dir = try makeTempDirectory()
        XCTAssertNil(Support.latestCrashReport(in: dir))
        let old = dir.appendingPathComponent("Hashmark-2026-01-01-000000.ips")
        let new = dir.appendingPathComponent("Hashmark-2026-02-01-000000.ips")
        let other = dir.appendingPathComponent("OtherApp-2026-03-01-000000.ips")
        for file in [old, new, other] { try Data("{}".utf8).write(to: file) }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -10)], ofItemAtPath: new.path)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: other.path)
        XCTAssertEqual(Support.latestCrashReport(in: dir)?.lastPathComponent, new.lastPathComponent)
    }

    func testAboutCreditsLinkToRepositoryAndFeedback() {
        let credits = Support.aboutCredits()
        XCTAssertEqual(credits.string, "Free and open source  ·  Send Feedback")
        XCTAssertEqual(credits.attribute(.link, at: 0, effectiveRange: nil) as? URL, Support.repository)
        let feedback = credits.attribute(.link, at: credits.length - 1, effectiveRange: nil) as? URL
        XCTAssertEqual(feedback?.scheme, "mailto")
    }
}

/// Mermaid ships compressed: what the app decompresses is exactly the vendored script.
final class CompressedMermaidTests: XCTestCase {
    func testShippedMermaidIsTheVendoredScript() throws {
        let shipped = try XCTUnwrap(MermaidRenderer.mermaidScript(), "mermaid.min.js.lzfse missing or unreadable")
        let vendored = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Hashmark/Resources/Vendor/mermaid.min.js")
        XCTAssertEqual(shipped, try String(contentsOf: vendored, encoding: .utf8))
        XCTAssertNil(Bundle.main.url(forResource: "mermaid.min", withExtension: "js"), "the uncompressed copy isn't shipped")
    }

    /// highlight.js and KaTeX ship compressed too: what loads is exactly the vendored scripts.
    func testShippedHighlightAndKaTeXAreTheVendoredScripts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for name in ["highlight.min.js", "katex.min.js"] {
            let (shipped, _) = try XCTUnwrap(ScriptEngine.script(name), "\(name).lzfse missing or unreadable")
            XCTAssertEqual(shipped, try String(contentsOf: root.appendingPathComponent("HashmarkCore/Resources/Vendor/\(name)"), encoding: .utf8))
            XCTAssertNil(ScriptEngine.resourceBundle.url(forResource: name, withExtension: nil), "the uncompressed copy isn't shipped")
        }
    }
}
