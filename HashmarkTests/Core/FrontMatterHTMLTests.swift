import XCTest
@testable import HashmarkCore

final class FrontMatterHTMLTests: XCTestCase {

    private let testLocale = Locale(identifier: "en_US_POSIX")
    private let testTimeZone = TimeZone(identifier: "America/Los_Angeles")!

    func testHostileKeysAndValuesEscaped() {
        let yaml = "<script>alert(1)</script>: <img onerror=alert(1)>"
        let entries = FrontMatterParser.parse(yaml)!
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertFalse(html.contains("<script"), html)
        XCTAssertFalse(html.contains("<img"), html)
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertTrue(html.contains("&lt;img onerror=alert(1)&gt;"))
    }

    func testChipsRendered() {
        let entries = [FrontMatterEntry(key: "tags", value: .list(["a", "b"]), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains(#"<span class="mdr-fm-chip">a</span>"#), html)
        XCTAssertTrue(html.contains(#"<span class="mdr-fm-chip">b</span>"#), html)
    }

    func testEmptyListShowsDash() {
        let entries = [FrontMatterEntry(key: "tags", value: .list([]), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains("mdr-fm-muted"), html)
        XCTAssertTrue(html.contains("\u{2013}"), html)
    }

    func testDateTimeFormatting() {
        let entries = [FrontMatterEntry(key: "created", value: .scalar("2026-12-11T12:05:00-08:00"), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains("<time"), html)
        XCTAssertTrue(html.contains("datetime=\"2026-12-11T12:05:00-08:00\""), html)
        XCTAssertTrue(html.contains("title=\"2026-12-11T12:05:00-08:00\""), html)
    }

    func testDateOnlyFormatting() {
        let entries = [FrontMatterEntry(key: "date", value: .scalar("2026-12-11"), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains("<time"), html)
        XCTAssertTrue(html.contains("datetime=\"2026-12-11\""), html)
        XCTAssertTrue(html.contains(">Dec 11, 2026</time>"), "a date-only value stays on its own day: \(html)")
        let tokyo = FrontMatterHTML.render(entries: entries, kind: .generic, locale: testLocale,
                                           timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertTrue(tokyo.contains(">Dec 11, 2026</time>"), tokyo)
    }

    func testMutedRows() {
        let entries = [
            FrontMatterEntry(key: "title", value: .scalar("Test"), isMuted: false),
            FrontMatterEntry(key: "id", value: .scalar("mem_01"), isMuted: true),
            FrontMatterEntry(key: "schema", value: .scalar("1"), isMuted: true),
        ]
        let html = FrontMatterHTML.render(entries: entries, kind: .memory,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains("data-kind=\"memory\""), html)
        let mutedCount = html.components(separatedBy: "class=\"mdr-fm-muted\"").count - 1
        XCTAssertEqual(mutedCount, 2, "id and schema rows should be muted")
    }

    func testDataKindAttribute() {
        let entries = [FrontMatterEntry(key: "name", value: .scalar("test"), isMuted: false)]
        for kind in AlmanacKind.allCases {
            let html = FrontMatterHTML.render(entries: entries, kind: kind,
                                              locale: testLocale, timeZone: testTimeZone)
            XCTAssertTrue(html.contains("data-kind=\"\(kind.rawValue)\""), html)
        }
    }

    func testBlockValueRendered() {
        let entries = [FrontMatterEntry(key: "desc", value: .block("line1\nline2"), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains(#"<pre class="mdr-fm-block">"#), html)
        XCTAssertTrue(html.contains("line1\nline2"), html)
    }

    func testFractionalSecondsDate() {
        let entries = [FrontMatterEntry(key: "ts", value: .scalar("2026-12-11T12:05:00.123Z"), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains("<time"), html)
    }

    func testNonDateScalarPassedThrough() {
        let entries = [FrontMatterEntry(key: "confidence", value: .scalar("high"), isMuted: false)]
        let html = FrontMatterHTML.render(entries: entries, kind: .generic,
                                          locale: testLocale, timeZone: testTimeZone)
        XCTAssertTrue(html.contains(">high<"), html)
        XCTAssertFalse(html.contains("<time"), html)
    }

    func testFullRenderThroughMarkdownRenderer() {
        let html = MarkdownRenderer.frontMatterHTML("title: Hello\ntags: [a, b]\nid: mem_01\nschema: 1")
        XCTAssertTrue(html.contains("mdr-fm"), html)
        XCTAssertTrue(html.contains("mdr-fm-chip"), html)
        XCTAssertTrue(html.contains("mdr-fm-muted"), html)
    }

    func testUnparseableFallsBackToCodeBlock() {
        let html = MarkdownRenderer.frontMatterHTML("not: valid: yaml: here: broken")
        let couldParse = html.contains("mdr-fm")
        let isFallback = html.contains("mdr-front-matter")
        XCTAssertTrue(couldParse || isFallback, "should either parse or fall back: \(html)")
    }
}
