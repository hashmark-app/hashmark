import XCTest
@testable import HashmarkCore

/// The compact layout: the title as the document's H1, the primary rows, and the rest behind "More".
final class FrontMatterLayoutTests: XCTestCase {
    private let locale = Locale(identifier: "en_US_POSIX")
    private let zone = TimeZone(identifier: "America/Los_Angeles")!

    private func layout(_ yaml: String, h1: Bool = false, url: URL? = nil) -> (FrontMatterLayout, AlmanacKind) {
        let entries = FrontMatterParser.parse(yaml)!
        let kind = AlmanacKindDetector.detect(entries: entries, fileURL: url)
        let ordered = FrontMatterOrdering.ordered(entries, kind: kind)
        return (FrontMatterLayout.make(ordered: ordered, kind: kind, bodyHasLeadingH1: h1), kind)
    }

    private func keys(_ rows: [FrontMatterEntry]) -> [String] { rows.map(\.key) }

    private let memory = """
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

    func testMemoryPrimaryRowsAndMoreInCanonicalOrder() {
        let (l, kind) = layout(memory)
        XCTAssertEqual(kind, .memory)
        XCTAssertEqual(l.heading, "Hashmark shows front matter as a table")
        XCTAssertEqual(keys(l.primary), ["kind", "tags", "agent", "updated", "confidence"])
        XCTAssertEqual(keys(l.more), ["source", "last_source", "created", "links", "supersedes", "custom_key", "id", "schema"])
    }

    func testSkillPrimaryRows() {
        let (l, kind) = layout("""
        name: release-notes
        description: Draft release notes.
        version: 1.2.0
        tools: [git.*]
        approvals: [git.push=ask]
        policy: claude
        tags: [release]
        schema: 1
        """)
        XCTAssertEqual(kind, .skill)
        XCTAssertEqual(l.heading, "release-notes")
        XCTAssertEqual(keys(l.primary), ["description", "version", "tools"])
        XCTAssertEqual(keys(l.more), ["approvals", "policy", "tags", "schema"])
    }

    func testRoutinePrimaryRows() {
        let (l, kind) = layout("name: weekly-plan\nschedule: \"0 9 * * 1\"\nenabled: true\nskill: weekly-plan\nagent: default\napproval: ask\nschema: 1")
        XCTAssertEqual(kind, .routine)
        XCTAssertEqual(l.heading, "weekly-plan")
        XCTAssertEqual(keys(l.primary), ["schedule", "enabled", "skill", "agent"])
        XCTAssertEqual(keys(l.more), ["approval", "schema"])
    }

    func testTitleWinsOverNameAndOnlyThatRowIsDropped() {
        let (l, _) = layout("title: A title\nname: a-name\nkind: project\nschema: 1")
        XCTAssertEqual(l.heading, "A title")
        XCTAssertTrue(keys(l.more).contains("name"))
        XCTAssertFalse((keys(l.primary) + keys(l.more)).contains("title"))
    }

    func testNoPromotionWhenBodyStartsWithH1() {
        let (l, _) = layout(memory, h1: true)
        XCTAssertNil(l.heading)
        XCTAssertEqual(keys(l.more).first, "title", "the title row stays, behind More: \(keys(l.more))")
    }

    func testEmptyTitleIsNotPromoted() {
        let (l, _) = layout("title: \"\"\nname: fallback\nkind: x\nschema: 1")
        XCTAssertEqual(l.heading, "fallback")
    }

    func testNonAlmanacShowsEverythingWhenSixRowsOrFewer() {
        let (l, kind) = layout("tags: [a]\ncreated: 2026-12-10\naliases: [x]\nauthor: me\ndraft: true\nweight: 3")
        XCTAssertEqual(kind, .generic)
        XCTAssertEqual(l.primary.count, 6)
        XCTAssertTrue(l.more.isEmpty)
    }

    func testNonAlmanacWithMoreThanSixRowsCollapsesTheRest() {
        let (l, _) = layout("a: 1\nb: 2\nc: 3\nd: 4\ne: 5\nf: 6\ng: 7\nh: 8")
        XCTAssertEqual(keys(l.primary), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(keys(l.more), ["g", "h"])
    }

    func testNonAlmanacTitleStillBecomesTheHeading() {
        let (l, _) = layout("title: Jekyll post\ndate: 2026-12-10\nlayout: post")
        XCTAssertEqual(l.heading, "Jekyll post")
        XCTAssertEqual(keys(l.primary), ["date", "layout"])
    }

    func testMemoryShapedFileWithoutSchemaIsNotCollapsedByKind() {
        let (l, kind) = layout("title: T\nkind: project\ntags: [a]\nsource: user\nupdated: 2026-12-10")
        XCTAssertEqual(kind, .memory)
        XCTAssertEqual(keys(l.primary), ["kind", "tags", "source", "updated"], "no schema key: all rows")
        XCTAssertTrue(l.more.isEmpty)
    }

    func testPrimaryEmptyFallsBackToTheCompactRule() {
        let (l, _) = layout("name: only-name\nschedule: \"* * * * *\"\nschema: 1")
        XCTAssertEqual(keys(l.primary), ["schedule"])
        let (l2, _) = layout("name: n\nschema: 1", url: URL(fileURLWithPath: "/x/routines/n.md"))
        XCTAssertEqual(keys(l2.primary), ["schema"], "nothing primary: shown, not hidden behind More")
        XCTAssertTrue(l2.more.isEmpty)
    }

    // MARK: HTML

    func testHTMLHasHeadingTableAndCollapsedDetails() {
        let (l, kind) = layout(memory)
        let html = FrontMatterHTML.render(layout: l, kind: kind, locale: locale, timeZone: zone)
        XCTAssertTrue(html.hasPrefix("<h1 class=\"mdr-fm-title\">Hashmark shows front matter as a table</h1><table class=\"mdr-front-matter mdr-fm\" data-line=\"1\" data-kind=\"memory\">"), html)
        XCTAssertTrue(html.contains("<details class=\"mdr-fm-more\"><summary>More</summary><table"), html)
        XCTAssertFalse(html.contains("<details class=\"mdr-fm-more\" open"), "collapsed by default")
        let details = html.range(of: "<details")!.lowerBound
        XCTAssertFalse(html[..<details].contains("last_source"), "More rows are not in the main table")
        XCTAssertTrue(html[details...].contains("<th scope=\"row\">last_source</th>"))
        XCTAssertEqual(html.components(separatedBy: "data-line=\"1\"").count - 1, 1, "only the main table maps to line 1")
    }

    func testNoDetailsWhenNothingIsCollapsed() {
        let (l, kind) = layout("tags: [a]\nauthor: me")
        let html = FrontMatterHTML.render(layout: l, kind: kind, locale: locale, timeZone: zone)
        XCTAssertFalse(html.contains("<details"), html)
        XCTAssertFalse(html.contains("<h1"), html)
    }

    func testHeadingIsEscaped() {
        let (l, kind) = layout("title: \"<script>alert(1)</script> & co\"\nkind: x\nschema: 1")
        let html = FrontMatterHTML.render(layout: l, kind: kind, locale: locale, timeZone: zone)
        XCTAssertFalse(html.contains("<script"), html)
        XCTAssertTrue(html.contains("&lt;script&gt;"), html)
    }

    func testMoreTableCarriesTheDataLineWhenThereIsNoMainTable() {
        let l = FrontMatterLayout(heading: nil, primary: [],
                                  more: [FrontMatterEntry(key: "k", value: .scalar("v"), isMuted: false)])
        let html = FrontMatterHTML.render(layout: l, kind: .generic)
        XCTAssertTrue(html.contains("data-line=\"1\""), html)
    }

    // MARK: Through the renderer

    private let almanacNote = "---\ntitle: Weekly plan\nkind: project\ntags: [a]\nsource: user\nschema: 1\n---\nBody text.\n"

    func testRendererPromotesTheTitleWhenTheBodyHasNoH1() {
        let html = MarkdownRenderer.render(almanacNote, options: RenderOptions(showFrontMatter: true)).html
        XCTAssertTrue(html.hasPrefix("<h1 class=\"mdr-fm-title\">Weekly plan</h1>"), html)
        XCTAssertFalse(html.contains("<th scope=\"row\">title</th>"), html)
        XCTAssertTrue(html.contains(">Body text.</p>"), html)
    }

    func testRendererKeepsTheTitleRowWhenTheBodyStartsWithAnH1() {
        let md = "---\ntitle: Weekly plan\nkind: project\nschema: 1\n---\n\n# Weekly plan\n\nText\n"
        let html = MarkdownRenderer.render(md, options: RenderOptions(showFrontMatter: true)).html
        XCTAssertFalse(html.contains("mdr-fm-title"), html)
        XCTAssertEqual(html.components(separatedBy: "<h1").count - 1, 1, "one H1, the document's own: \(html)")
        XCTAssertTrue(html.contains("<th scope=\"row\">title</th>"), html)
    }

    func testRendererTreatsAnH1AfterOtherContentAsNotLeading() {
        let md = "---\nname: n\nschedule: x\nschema: 1\n---\nIntro paragraph.\n\n# Later\n"
        let html = MarkdownRenderer.render(md, options: RenderOptions(showFrontMatter: true)).html
        XCTAssertTrue(html.hasPrefix("<h1 class=\"mdr-fm-title\">n</h1>"), html)
    }

    func testHiddenFrontMatterAddsNoHeading() {
        let html = MarkdownRenderer.render(almanacNote).html
        XCTAssertFalse(html.contains("mdr-fm"), html)
        XCTAssertFalse(html.contains("Weekly plan"), html)
    }

    func testHeadingsListDoesNotIncludeThePromotedTitle() {
        let rendered = MarkdownRenderer.render(almanacNote, options: RenderOptions(showFrontMatter: true))
        XCTAssertTrue(rendered.headings.isEmpty, "outline lines still match the source: \(rendered.headings)")
    }
}
