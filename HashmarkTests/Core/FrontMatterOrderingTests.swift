import XCTest
@testable import HashmarkCore

final class FrontMatterOrderingTests: XCTestCase {

    // MARK: - Kind detection

    func testMemoryDetectedByKeys() {
        let entries = FrontMatterParser.parse("title: Test\nkind: project\nconfidence: high\nid: mem_01JF8Q\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .memory)
    }

    func testMemoryDetectedByIDPrefix() {
        let entries = FrontMatterParser.parse("title: Test\nid: mem_01JF8Q\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .memory)
    }

    func testSkillDetectedByKeys() {
        let entries = FrontMatterParser.parse("name: release-notes\ntools: [git.*]\napprovals: [git.push=ask]\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .skill)
    }

    func testSkillDetectedByHint() {
        let entries = FrontMatterParser.parse("name: test\ndescription: A test\nschema: 1")!
        let url = URL(fileURLWithPath: "/Users/test/skills/test/SKILL.md")
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries, fileURL: url), .skill)
    }

    func testRoutineDetectedBySchedule() {
        let entries = FrontMatterParser.parse("name: weekly-plan\nschedule: \"0 9 * * 1\"\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .routine)
    }

    func testPlanDetectedByIDPrefix() {
        let entries = FrontMatterParser.parse("id: plan_01JF8S\nstatus: done\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .plan)
    }

    func testGenericForUnknown() {
        let entries = FrontMatterParser.parse("title: Random\nauthor: Bob")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .generic)
    }

    func testHintFromPathComponent() {
        let entries = FrontMatterParser.parse("title: Test\nschema: 1")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries,
            fileURL: URL(fileURLWithPath: "/memory/projects/test.md")), .memory)
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries,
            fileURL: URL(fileURLWithPath: "/routines/test.md")), .routine)
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries,
            fileURL: URL(fileURLWithPath: "/plans/test.md")), .plan)
    }

    func testSchemaStringHonored() {
        let entries = FrontMatterParser.parse("title: Test\nschema: memory")!
        XCTAssertEqual(AlmanacKindDetector.detect(entries: entries), .memory)
    }

    // MARK: - Ordering (memory fixture)

    func testMemoryOrdering() {
        let yaml = """
        title: Hashmark shows front matter as a table
        kind: project
        tags: [hashmark, front-matter, design]
        agent: claude-desktop
        source: conv_01JF8Q
        last_source: run_8fa3
        created: 2026-12-09T14:02:00-08:00
        updated: 2026-12-11T12:05:00-08:00
        confidence: high
        links: [projects/almanac.md, mem_01JF8Q2K, decisions/index-sqlite-split.md]
        supersedes: mem_01JF8QOLD1
        id: mem_01JF8QFULL
        schema: 1
        """
        let entries = FrontMatterParser.parse(yaml)!
        let kind = AlmanacKindDetector.detect(entries: entries)
        XCTAssertEqual(kind, .memory)
        let ordered = FrontMatterOrdering.ordered(entries, kind: kind)
        let keys = ordered.map(\.key)
        XCTAssertEqual(keys, ["title", "kind", "tags", "agent", "source", "last_source",
                               "created", "updated", "confidence", "links", "supersedes",
                               "id", "schema"])
        XCTAssertTrue(ordered.last!.isMuted, "schema should be muted")
        XCTAssertTrue(ordered[ordered.count - 2].isMuted, "id should be muted")
    }

    // MARK: - Ordering (skill fixture)

    func testSkillOrdering() {
        let yaml = """
        name: release-notes
        description: Draft release notes from merged pull requests.
        version: 1.2.0
        tools: [almanac.memory.search, hashmark.outline, git.*]
        approvals: [git.push=ask, mail.send=ask]
        policy: claude
        tags: [release, writing]
        updated: 2026-12-11T12:05:00-08:00
        source: user
        schema: 1
        """
        let entries = FrontMatterParser.parse(yaml)!
        let kind = AlmanacKindDetector.detect(entries: entries)
        XCTAssertEqual(kind, .skill)
        let ordered = FrontMatterOrdering.ordered(entries, kind: kind)
        let keys = ordered.map(\.key)
        XCTAssertEqual(keys, ["name", "description", "version", "tools", "approvals", "policy",
                               "tags", "updated", "source", "schema"])
        XCTAssertTrue(ordered.last!.isMuted)
    }

    // MARK: - Ordering (routine fixture)

    func testRoutineOrdering() {
        let yaml = """
        schema: 1
        name: weekly-plan
        schedule: "0 9 * * 1"
        agent: default
        skill: weekly-plan
        approval: ask
        """
        let entries = FrontMatterParser.parse(yaml)!
        let kind = AlmanacKindDetector.detect(entries: entries)
        XCTAssertEqual(kind, .routine)
        let ordered = FrontMatterOrdering.ordered(entries, kind: kind)
        let keys = ordered.map(\.key)
        XCTAssertEqual(keys, ["name", "schedule", "skill", "agent", "approval", "schema"])
        XCTAssertTrue(ordered.last!.isMuted)
    }

    // MARK: - Ordering (plan fixture)

    func testPlanOrdering() {
        let yaml = """
        schema: 1
        id: plan_01JF8S
        status: done
        conv: conv_01JF8R
        owner: skipper
        run: run_8fa3
        title: Tidy the Almanac fixtures
        created: 2026-12-11T11:50:00-08:00
        updated: 2026-12-11T12:06:00-08:00
        reviewer: todd
        """
        let entries = FrontMatterParser.parse(yaml)!
        let kind = AlmanacKindDetector.detect(entries: entries)
        XCTAssertEqual(kind, .plan)
        let ordered = FrontMatterOrdering.ordered(entries, kind: kind)
        let keys = ordered.map(\.key)
        XCTAssertEqual(keys.last, "schema")
        XCTAssertEqual(keys[keys.count - 2], "id")
        XCTAssertTrue(ordered.last!.isMuted)
        XCTAssertTrue(ordered[ordered.count - 2].isMuted)
        XCTAssertEqual(keys.first, "status", "plan file order, except id/schema last")
    }

    // MARK: - Unknown keys in file order

    func testUnknownKeysInFileOrder() {
        let yaml = """
        title: Test
        kind: project
        custom_a: hello
        custom_b: world
        id: mem_01TEST
        schema: 1
        """
        let entries = FrontMatterParser.parse(yaml)!
        let ordered = FrontMatterOrdering.ordered(entries, kind: .memory)
        let keys = ordered.map(\.key)
        let customAIndex = keys.firstIndex(of: "custom_a")!
        let customBIndex = keys.firstIndex(of: "custom_b")!
        let idIndex = keys.firstIndex(of: "id")!
        let schemaIndex = keys.firstIndex(of: "schema")!
        XCTAssertLessThan(customAIndex, customBIndex)
        XCTAssertLessThan(customBIndex, idIndex)
        XCTAssertLessThan(idIndex, schemaIndex)
    }
}
