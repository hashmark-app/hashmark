import CoreSpotlight
import XCTest
@testable import HashmarkCore

final class SpotlightMetadataTests: XCTestCase {

    // MARK: - Fixtures

    private let memoryNote = """
        ---
        schema: 1
        id: mem_01JF8Q2K
        kind: preference
        title: Prefers short plain answers
        created: 2026-12-11T10:02:00-08:00
        updated: 2026-12-11T10:02:00-08:00
        source: conv_01JF8Q
        confidence: high
        tags: [style, writing]
        agent: skipper
        description: Keep answers short and plain.
        ---
        Keep answers short and plain. Lead with the answer.
        """

    private let skillNote = """
        ---
        schema: 1
        name: morning-brief
        description: Summarize the plan files that changed overnight.
        tools: [almanac.memory.search, hashmark.outline]
        approvals: [mail.send=ask]
        policy: claude
        skill: morning-brief
        ---
        Steps in plain Markdown that the agent follows.
        """

    private let routineNote = """
        ---
        schema: 1
        name: inbox-triage
        schedule: "0 * * * *"
        agent: default
        approval: ask
        enabled: false
        description: Hourly pass over the inbox.
        ---
        Group new mail into needs reply, waiting, and ignore.
        """

    private let planNote = """
        ---
        schema: 1
        id: plan_01JF8S
        status: done
        conv: conv_01JF8R
        owner: skipper
        title: Tidy the Almanac fixtures
        created: 2026-12-11T11:50:00-08:00
        updated: 2026-12-11T12:06:00-08:00
        ---
        # Tidy the Almanac fixtures
        - [x] Lay the fixtures out
        - [x] Add one memory of every kind
        """

    private let plainMarkdown = """
        # Meeting Notes

        These are plain notes with no front matter.

        - Item one
        - Item two
        """

    // MARK: - Mapping tests

    func testMemoryNoteMapping() {
        let url = URL(fileURLWithPath: "/tmp/memory/preferences.md")
        let meta = SpotlightMetadata(markdown: memoryNote, fileURL: url)
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.title, "Prefers short plain answers")
        XCTAssertEqual(attrs.displayName, "Prefers short plain answers")
        XCTAssertEqual(attrs.keywords, ["style", "writing"])
        XCTAssertEqual(attrs.authorNames, ["skipper"])
        XCTAssertEqual(attrs.contentDescription, "Keep answers short and plain.")
        XCTAssertNotNil(attrs.contentCreationDate)
        XCTAssertNotNil(attrs.contentModificationDate)
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.kindKey) as? String, "preference")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.confidenceKey) as? String, "high")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.sourceKey) as? String, "conv_01JF8Q")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.schemaKey) as? NSNumber, NSNumber(value: 1))
    }

    func testSkillNoteMapping() {
        let url = URL(fileURLWithPath: "/tmp/skills/morning-brief/SKILL.md")
        let meta = SpotlightMetadata(markdown: skillNote, fileURL: url)
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.title, "morning-brief")
        XCTAssertEqual(attrs.contentDescription, "Summarize the plan files that changed overnight.")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.skillKey) as? String, "morning-brief")
    }

    func testRoutineNoteMapping() {
        let url = URL(fileURLWithPath: "/tmp/routines/inbox-triage.md")
        let meta = SpotlightMetadata(markdown: routineNote, fileURL: url)
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.title, "inbox-triage")
        XCTAssertEqual(attrs.contentDescription, "Hourly pass over the inbox.")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.enabledKey) as? NSNumber, NSNumber(value: false))
    }

    func testPlanNoteMapping() {
        let url = URL(fileURLWithPath: "/tmp/plans/2026-12-11-almanac-fixtures.md")
        let meta = SpotlightMetadata(markdown: planNote, fileURL: url)
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.title, "Tidy the Almanac fixtures")
        XCTAssertNotNil(attrs.contentCreationDate)
        XCTAssertNotNil(attrs.contentModificationDate)
    }

    func testPlainMarkdownWithNoFrontMatter() {
        let url = URL(fileURLWithPath: "/tmp/notes/meeting.md")
        let meta = SpotlightMetadata(markdown: plainMarkdown, fileURL: url)
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.title, "Meeting Notes")
        XCTAssertEqual(attrs.displayName, "Meeting Notes")
        XCTAssertNil(attrs.keywords)
        XCTAssertNil(attrs.authorNames)
        XCTAssertNil(attrs.contentDescription)
        XCTAssertNil(attrs.contentCreationDate)
        XCTAssertNil(attrs.contentModificationDate)
        XCTAssertTrue(attrs.textContent?.contains("Meeting Notes") == true)
        XCTAssertTrue(attrs.textContent?.contains("Item one") == true)
    }

    // MARK: - Title fallback

    func testTitleFallbackOrder() {
        let withTitle = "---\ntitle: From Title\nname: From Name\n---\n# From Heading\n"
        let m1 = SpotlightMetadata(markdown: withTitle, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(m1.title, "From Title")

        let withNameOnly = "---\nname: From Name\n---\n# From Heading\n"
        let m2 = SpotlightMetadata(markdown: withNameOnly, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(m2.title, "From Name")

        let withHeadingOnly = "# From Heading\n\nSome body text.\n"
        let m3 = SpotlightMetadata(markdown: withHeadingOnly, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(m3.title, "From Heading")

        let noTitleNoHeading = "Some body text with no heading.\n"
        let m4 = SpotlightMetadata(markdown: noTitleNoHeading, fileURL: URL(fileURLWithPath: "/tmp/readme.md"))
        XCTAssertEqual(m4.title, "readme")
    }

    // MARK: - Front matter excluded from textContent

    func testFrontMatterExcludedFromTextContent() {
        let meta = SpotlightMetadata(markdown: memoryNote, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertFalse(meta.textContent.contains("schema:"))
        XCTAssertFalse(meta.textContent.contains("mem_01JF8Q2K"))
        XCTAssertTrue(meta.textContent.contains("Keep answers short"))
    }

    func testBodyComesFromTheSourceNotThePreprocessedText() {
        let md = "---\r\ntitle: Math\r\ntags: [a]\r\n---\r\n\r\nEnergy is $E = mc^2$ here.\r\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/math.md"))
        XCTAssertTrue(meta.textContent.hasPrefix("Energy is $E = mc^2$ here."), meta.textContent)
        XCTAssertFalse(meta.textContent.contains("mdrm"), "no math placeholders: \(meta.textContent)")
        XCTAssertFalse(meta.textContent.contains("title:"), meta.textContent)
    }

    func testBodyKeepsADocumentThatOnlyStartsWithARule() {
        let md = "---\nJust a rule, then text\n---\nMore\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/rule.md"))
        XCTAssertEqual(meta.textContent, md, "no colon: not front matter, nothing is dropped")
    }

    func testEmptyTitleFallsBackToName() {
        let md = "---\ntitle: \"\"\nname: weekly-plan\n---\nBody\n"
        XCTAssertEqual(SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/x.md")).title, "weekly-plan")
    }

    // MARK: - Date parsing

    func testDateOnlyParsing() {
        let md = "---\ncreated: 2026-12-11\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertNotNil(meta.contentCreationDate)
        let cal = Calendar(identifier: .gregorian)
        // A calendar day: midnight where the Mac is, so it shows as the 11th in Finder.
        let components = cal.dateComponents(in: .current, from: meta.contentCreationDate!)
        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 12)
        XCTAssertEqual(components.day, 11)
    }

    func testDateTimeParsing() {
        let md = "---\nupdated: 2026-12-11T10:02:00-08:00\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertNotNil(meta.contentModificationDate)
    }

    func testDateTimeWithFractionalSeconds() {
        let md = "---\ncreated: 2026-12-11T10:02:00.123Z\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertNotNil(meta.contentCreationDate)
    }

    func testInvalidDateLeftNil() {
        let md = "---\ncreated: not-a-date\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertNil(meta.contentCreationDate)
    }

    // MARK: - Tags: scalar vs list

    func testTagsScalar() {
        let md = "---\ntags: single-tag\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(meta.keywords, ["single-tag"])
    }

    func testTagsList() {
        let md = "---\ntags: [a, b, c]\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(meta.keywords, ["a", "b", "c"])
    }

    func testTagsBlockList() {
        let md = "---\ntags:\n  - alpha\n  - beta\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        XCTAssertEqual(meta.keywords, ["alpha", "beta"])
    }

    // MARK: - Custom attribute keys and searchability

    func testCustomAttributeKeyNames() {
        XCTAssertEqual(SpotlightMetadata.kindKey.keyName, "com_toddw_hashmark_kind")
        XCTAssertEqual(SpotlightMetadata.schemaKey.keyName, "com_toddw_hashmark_schema")
        XCTAssertEqual(SpotlightMetadata.sourceKey.keyName, "com_toddw_hashmark_source")
        XCTAssertEqual(SpotlightMetadata.lastSourceKey.keyName, "com_toddw_hashmark_last_source")
        XCTAssertEqual(SpotlightMetadata.confidenceKey.keyName, "com_toddw_hashmark_confidence")
        XCTAssertEqual(SpotlightMetadata.skillKey.keyName, "com_toddw_hashmark_skill")
        XCTAssertEqual(SpotlightMetadata.enabledKey.keyName, "com_toddw_hashmark_enabled")
    }

    func testCustomAttributeSearchability() {
        XCTAssertTrue(SpotlightMetadata.kindKey.isSearchable)
        XCTAssertTrue(SpotlightMetadata.kindKey.isSearchableByDefault)
        XCTAssertTrue(SpotlightMetadata.confidenceKey.isSearchable)
        XCTAssertTrue(SpotlightMetadata.confidenceKey.isSearchableByDefault)
        XCTAssertTrue(SpotlightMetadata.skillKey.isSearchable)
        XCTAssertTrue(SpotlightMetadata.skillKey.isSearchableByDefault)
        XCTAssertTrue(SpotlightMetadata.sourceKey.isSearchable)
        XCTAssertFalse(SpotlightMetadata.sourceKey.isSearchableByDefault)
        XCTAssertTrue(SpotlightMetadata.lastSourceKey.isSearchable)
        XCTAssertFalse(SpotlightMetadata.lastSourceKey.isSearchableByDefault)
        XCTAssertFalse(SpotlightMetadata.schemaKey.isSearchable)
        XCTAssertFalse(SpotlightMetadata.enabledKey.isSearchable)
    }

    func testCustomAttributeValuesReadBack() {
        let md = """
            ---
            kind: preference
            schema: 1
            source: conv_01
            last_source: conv_02
            confidence: high
            skill: morning-brief
            enabled: true
            ---
            Body
            """
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)

        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.kindKey) as? String, "preference")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.schemaKey) as? NSNumber, NSNumber(value: 1))
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.sourceKey) as? String, "conv_01")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.lastSourceKey) as? String, "conv_02")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.confidenceKey) as? String, "high")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.skillKey) as? String, "morning-brief")
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.enabledKey) as? NSNumber, NSNumber(value: true))
    }

    func testSchemaAsStringWhenNotIntegral() {
        let md = "---\nschema: memory/v2\n---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/test.md"))
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)
        XCTAssertEqual(attrs.value(forCustomKey: SpotlightMetadata.schemaKey) as? String, "memory/v2")
    }

    // MARK: - Hostile and huge input

    func testEmptyStringDoesNotCrash() {
        let meta = SpotlightMetadata(markdown: "", fileURL: URL(fileURLWithPath: "/tmp/empty.md"))
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)
        XCTAssertEqual(attrs.title, "empty")
    }

    func testHugeInputDoesNotCrash() {
        let huge = "---\ntitle: Big\n---\n" + String(repeating: "word ", count: 200_000)
        let meta = SpotlightMetadata(markdown: huge, fileURL: URL(fileURLWithPath: "/tmp/huge.md"))
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)
        XCTAssertEqual(attrs.title, "Big")
        XCTAssertTrue((attrs.textContent?.utf8.count ?? 0) <= DocumentIndex.spotlightByteLimit + 10)
    }

    func testBinaryGarbageDoesNotCrash() {
        let garbage = "---\n\0\0\0: \0\0\0\n---\n\0\0\0"
        let meta = SpotlightMetadata(markdown: garbage, fileURL: URL(fileURLWithPath: "/tmp/garbage.md"))
        let attrs = CSSearchableItemAttributeSet(contentType: .plainText)
        meta.apply(to: attrs)
        XCTAssertNotNil(attrs.title)
    }

    func testDeeplyNestedFrontMatterDoesNotCrash() {
        var yaml = "title: Deep\n"
        for i in 0..<100 { yaml += "key\(i): value\(i)\n" }
        let md = "---\n\(yaml)---\nBody\n"
        let meta = SpotlightMetadata(markdown: md, fileURL: URL(fileURLWithPath: "/tmp/deep.md"))
        XCTAssertEqual(meta.title, "Deep")
    }

    // MARK: - importerAttributes

    func testImporterAttributesMemoryNote() {
        let url = URL(fileURLWithPath: "/tmp/memory/preferences.md")
        let meta = SpotlightMetadata(markdown: memoryNote, fileURL: url)
        let attrs = meta.importerAttributes

        XCTAssertEqual(attrs[kMDItemTitle as String] as? String, "Prefers short plain answers")
        XCTAssertEqual(attrs[kMDItemDisplayName as String] as? String, "Prefers short plain answers")
        XCTAssertEqual(attrs[kMDItemKeywords as String] as? [String], ["style", "writing"])
        XCTAssertEqual(attrs[kMDItemAuthors as String] as? [String], ["skipper"])
        XCTAssertEqual(attrs[kMDItemDescription as String] as? String, "Keep answers short and plain.")
        XCTAssertNotNil(attrs[kMDItemContentCreationDate as String] as? Date)
        XCTAssertNotNil(attrs[kMDItemContentModificationDate as String] as? Date)
        XCTAssertEqual(attrs[SpotlightMetadata.kindKeyName] as? String, "preference")
        XCTAssertEqual(attrs[SpotlightMetadata.confidenceKeyName] as? String, "high")
        XCTAssertEqual(attrs[SpotlightMetadata.sourceKeyName] as? String, "conv_01JF8Q")
        XCTAssertEqual(attrs[SpotlightMetadata.schemaKeyName] as? NSNumber, NSNumber(value: 1))
    }

    func testImporterAttributesSkillNote() {
        let url = URL(fileURLWithPath: "/tmp/skills/morning-brief/SKILL.md")
        let meta = SpotlightMetadata(markdown: skillNote, fileURL: url)
        let attrs = meta.importerAttributes

        XCTAssertEqual(attrs[kMDItemTitle as String] as? String, "morning-brief")
        XCTAssertEqual(attrs[kMDItemDescription as String] as? String, "Summarize the plan files that changed overnight.")
        XCTAssertEqual(attrs[SpotlightMetadata.skillKeyName] as? String, "morning-brief")
    }

    func testImporterAttributesRoutineNote() {
        let url = URL(fileURLWithPath: "/tmp/routines/inbox-triage.md")
        let meta = SpotlightMetadata(markdown: routineNote, fileURL: url)
        let attrs = meta.importerAttributes

        XCTAssertEqual(attrs[kMDItemTitle as String] as? String, "inbox-triage")
        XCTAssertEqual(attrs[kMDItemDescription as String] as? String, "Hourly pass over the inbox.")
        XCTAssertEqual(attrs[SpotlightMetadata.enabledKeyName] as? NSNumber, NSNumber(value: false))
    }

    func testImporterAttributesPlainMarkdownWithNoFrontMatter() {
        let url = URL(fileURLWithPath: "/tmp/notes/meeting.md")
        let meta = SpotlightMetadata(markdown: plainMarkdown, fileURL: url)
        let attrs = meta.importerAttributes

        XCTAssertEqual(attrs[kMDItemTitle as String] as? String, "Meeting Notes")
        XCTAssertEqual(attrs[kMDItemDisplayName as String] as? String, "Meeting Notes")
        XCTAssertNil(attrs[kMDItemKeywords as String])
        XCTAssertNil(attrs[kMDItemAuthors as String])
        XCTAssertNil(attrs[kMDItemDescription as String])
        XCTAssertNil(attrs[kMDItemContentCreationDate as String])
        XCTAssertNil(attrs[kMDItemContentModificationDate as String])
        XCTAssertTrue((attrs[kMDItemTextContent as String] as? String)?.contains("Meeting Notes") == true)
        XCTAssertTrue((attrs[kMDItemTextContent as String] as? String)?.contains("Item one") == true)
    }

    func testImporterAttributesDateTypes() {
        let url = URL(fileURLWithPath: "/tmp/memory/preferences.md")
        let meta = SpotlightMetadata(markdown: memoryNote, fileURL: url)
        let attrs = meta.importerAttributes
        XCTAssertTrue(attrs[kMDItemContentCreationDate as String] is Date)
        XCTAssertTrue(attrs[kMDItemContentModificationDate as String] is Date)
    }

    func testImporterAttributesArrayTypes() {
        let url = URL(fileURLWithPath: "/tmp/memory/preferences.md")
        let meta = SpotlightMetadata(markdown: memoryNote, fileURL: url)
        let attrs = meta.importerAttributes
        XCTAssertTrue(attrs[kMDItemKeywords as String] is [String])
        XCTAssertTrue(attrs[kMDItemAuthors as String] is [String])
    }

    func testImporterAttributesAbsentKeysOmitted() {
        let url = URL(fileURLWithPath: "/tmp/notes/meeting.md")
        let meta = SpotlightMetadata(markdown: plainMarkdown, fileURL: url)
        let attrs = meta.importerAttributes
        XCTAssertNil(attrs[SpotlightMetadata.kindKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.skillKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.confidenceKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.sourceKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.lastSourceKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.schemaKeyName])
        XCTAssertNil(attrs[SpotlightMetadata.enabledKeyName])
    }

    func testImporterAttributesKeyNamesMatchCSKeys() {
        XCTAssertEqual(SpotlightMetadata.kindKeyName, SpotlightMetadata.kindKey.keyName)
        XCTAssertEqual(SpotlightMetadata.schemaKeyName, SpotlightMetadata.schemaKey.keyName)
        XCTAssertEqual(SpotlightMetadata.sourceKeyName, SpotlightMetadata.sourceKey.keyName)
        XCTAssertEqual(SpotlightMetadata.lastSourceKeyName, SpotlightMetadata.lastSourceKey.keyName)
        XCTAssertEqual(SpotlightMetadata.confidenceKeyName, SpotlightMetadata.confidenceKey.keyName)
        XCTAssertEqual(SpotlightMetadata.skillKeyName, SpotlightMetadata.skillKey.keyName)
        XCTAssertEqual(SpotlightMetadata.enabledKeyName, SpotlightMetadata.enabledKey.keyName)
    }
}
