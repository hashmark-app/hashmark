import XCTest
@testable import HashmarkCore

final class FrontMatterParsingTests: XCTestCase {

    func testSimpleScalars() {
        let entries = FrontMatterParser.parse("title: Hello\nauthor: World")!
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].key, "title")
        XCTAssertEqual(entries[0].value, .scalar("Hello"))
        XCTAssertEqual(entries[1].key, "author")
        XCTAssertEqual(entries[1].value, .scalar("World"))
    }

    func testQuotedScalars() {
        let entries = FrontMatterParser.parse("title: \"Hello World\"\nname: 'Bob'")!
        XCTAssertEqual(entries[0].value, .scalar("Hello World"))
        XCTAssertEqual(entries[1].value, .scalar("Bob"))
    }

    func testTrailingComment() {
        let entries = FrontMatterParser.parse("title: Hello # a comment\nplain: value")!
        XCTAssertEqual(entries[0].value, .scalar("Hello"))
        XCTAssertEqual(entries[1].value, .scalar("value"))
    }

    func testQuotedValueKeepsHash() {
        let entries = FrontMatterParser.parse("title: \"Hello # World\"")!
        XCTAssertEqual(entries[0].value, .scalar("Hello # World"))
    }

    func testCommentLinesIgnored() {
        let entries = FrontMatterParser.parse("# comment\ntitle: Hello\n# another")!
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].key, "title")
    }

    func testFlowList() {
        let entries = FrontMatterParser.parse("tags: [a, b, \"c, d\"]")!
        XCTAssertEqual(entries[0].value, .list(["a", "b", "c, d"]))
    }

    func testEmptyFlowList() {
        let entries = FrontMatterParser.parse("tags: []")!
        XCTAssertEqual(entries[0].value, .list([]))
    }

    func testBlockList() {
        let yaml = "items:\n  - one\n  - two\n  - three"
        let entries = FrontMatterParser.parse(yaml)!
        XCTAssertEqual(entries[0].value, .list(["one", "two", "three"]))
    }

    func testBlockScalarLiteral() {
        let yaml = "description: |\n  Line one\n  Line two"
        let entries = FrontMatterParser.parse(yaml)!
        XCTAssertEqual(entries[0].value, .block("Line one\nLine two"))
    }

    func testBlockScalarFolded() {
        let yaml = "description: >\n  Line one\n  Line two"
        let entries = FrontMatterParser.parse(yaml)!
        XCTAssertEqual(entries[0].value, .block("Line one Line two"))
    }

    func testNestedMapKeptRaw() {
        let yaml = "title: Test\nnested:\n  foo: bar\n  baz: qux"
        let entries = FrontMatterParser.parse(yaml)!
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].value, .scalar("Test"))
        if case .block(let text) = entries[1].value {
            XCTAssertTrue(text.contains("foo: bar"))
            XCTAssertTrue(text.contains("baz: qux"))
        } else {
            XCTFail("Expected block value for nested map, got \(entries[1].value)")
        }
    }

    func testNilForGarbage() {
        XCTAssertNil(FrontMatterParser.parse(""))
        XCTAssertNil(FrontMatterParser.parse("   "))
        XCTAssertNil(FrontMatterParser.parse("\n\n\n"))
    }

    func testPreprocessorFrontMatterRule() {
        let md = "---\ntitle: Hello\n---\nBody\n"
        let preprocessed = MarkdownPreprocessor.process(md)
        XCTAssertEqual(preprocessed.frontMatter, "title: Hello")

        let noColon = "---\nJust text\n---\n"
        let preprocessedNoColon = MarkdownPreprocessor.process(noColon)
        XCTAssertNil(preprocessedNoColon.frontMatter, "no colon means no front matter")

        let tooLong = "---\n" + (0..<1001).map { "line\($0)" }.joined(separator: "\n") + "\n---\n"
        let preprocessedLong = MarkdownPreprocessor.process(tooLong)
        XCTAssertNil(preprocessedLong.frontMatter, "1,001 lines exceeds the limit")
    }

    func testBooleanAndNumericScalars() {
        let entries = FrontMatterParser.parse("enabled: true\ncount: 42\nversion: 1.2.0")!
        XCTAssertEqual(entries[0].value, .scalar("true"))
        XCTAssertEqual(entries[1].value, .scalar("42"))
        XCTAssertEqual(entries[2].value, .scalar("1.2.0"))
    }

    func testEmptyValue() {
        let entries = FrontMatterParser.parse("title: Hello\nempty:\nnext: value")!
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0].value, .scalar("Hello"))
        XCTAssertEqual(entries[1].value, .scalar(""))
        XCTAssertEqual(entries[2].value, .scalar("value"))
    }
}
