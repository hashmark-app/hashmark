import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// `hashmark cat`: output compared with golden files (HashmarkTests/Fixtures). Regenerate
/// with HASHMARK_UPDATE_GOLDEN=1 after an intended change, and review the diff.
final class CLICatTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    /// Renders Fixtures/<source> and compares it with Fixtures/<name>; returns the output.
    @discardableResult
    private func check(_ name: String, source: String = "cli-rich.md", styled: Bool, width: Int?,
                       frontMatter: Bool = false) throws -> String {
        let markdown = try String(contentsOf: fixtures.appendingPathComponent(source), encoding: .utf8)
        let output = TerminalRenderer.render(markdown, options: .init(styled: styled, width: width, frontMatter: frontMatter))
        let golden = fixtures.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["HASHMARK_UPDATE_GOLDEN"] == "1" {
            try output.write(to: golden, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(output, try String(contentsOf: golden, encoding: .utf8), "differs from \(name)")
        return output
    }

    /// A task item shows only its checkbox: no bullet in front of it (numbered ones keep the number).
    func testTaskItemsShowOnlyTheirCheckbox() throws {
        let styled = try check("cli-tasks.styled.txt", source: "cli-tasks.md", styled: true, width: 60)
        let plain = try check("cli-tasks.plain.txt", source: "cli-tasks.md", styled: false, width: nil)
        for line in styled.split(separator: "\n") where line.contains("☑") || line.contains("☐") {
            XCTAssertFalse(line.contains("•") || line.contains("◦"), "bullet before a checkbox: \(line)")
        }
        XCTAssertTrue(plain.hasPrefix("[x] Done item\n[ ] Open item with `code`\n- Plain item\n"), plain)
        XCTAssertTrue(plain.contains("1. [x] Numbered task"), plain)
    }

    /// Front matter is left out unless asked for; with --front-matter it's shown (dimmed when styled).
    func testFrontMatterIsHiddenUnlessAskedFor() throws {
        for styled in [false, true] {
            let kind = styled ? "styled" : "plain"
            let hidden = try check("cli-front-matter.\(kind).txt", source: "cli-front-matter.md", styled: styled, width: 60)
            XCTAssertFalse(hidden.contains("title:") || hidden.contains("---"), hidden)
            let shown = try check("cli-front-matter.shown.\(kind).txt", source: "cli-front-matter.md", styled: styled,
                                  width: 60, frontMatter: true)
            XCTAssertTrue(shown.contains("title: Front matter"), shown)
            if styled { XCTAssertTrue(shown.contains("\u{1B}[2mtitle: Front matter\u{1B}[0m"), "dimmed") }
        }
    }

    /// A link's underline runs unbroken across the spaces in its text: no style reset between its
    /// words (also with emphasis inside, and on both lines when it wraps).
    func testLinkUnderlineIsContinuousAcrossSpaces() throws {
        let styled = try check("cli-links.styled.txt", source: "cli-links.md", styled: true, width: 40)
        let link = "\u{1B}[4;38;5;75m"
        XCTAssertTrue(styled.contains(link + "link with several words\u{1B}[0m"), "one underlined span")
        for line in styled.split(separator: "\n") {
            // Every space inside a link's OSC 8 span is itself underlined.
            var rest = Substring(line)
            while let open = rest.range(of: "\u{1B}]8;;https://"), let close = rest[open.upperBound...].range(of: "\u{1B}]8;;\u{1B}\\") {
                let span = rest[open.upperBound..<close.lowerBound]
                for segment in span.components(separatedBy: "\u{1B}[") where segment.contains(" ") {
                    XCTAssertTrue(segment.hasPrefix("4;") || segment.hasPrefix("3;4;") || segment.hasPrefix("1;4;"),
                                  "a space in a link without underline: \(segment.debugDescription)")
                }
                rest = rest[close.upperBound...]
            }
        }
        try check("cli-links.plain.txt", source: "cli-links.md", styled: false, width: nil)
    }

    /// Piped (or NO_COLOR): plain text, no escape sequences, link targets written out, no wrapping.
    func testPlainOutputMatchesGolden() throws {
        try check("cli-rich.plain.txt", styled: false, width: nil)
        let source = try String(contentsOf: fixtures.appendingPathComponent("cli-rich.md"), encoding: .utf8)
        XCTAssertFalse(TerminalRenderer.render(source, options: .init(styled: false, width: nil)).contains("\u{1B}"))
    }

    /// A terminal: ANSI styles, highlighted code, OSC 8 links, wrapped to the width.
    func testStyledOutputMatchesGolden() throws {
        try check("cli-rich.styled.txt", styled: true, width: 60)
        let source = try String(contentsOf: fixtures.appendingPathComponent("cli-rich.md"), encoding: .utf8)
        let styled = TerminalRenderer.render(source, options: .init(styled: true, width: 60))
        XCTAssertTrue(styled.contains("\u{1B}]8;;https://example.com/hashmark\u{1B}\\"), "OSC 8 link")
        XCTAssertTrue(styled.contains("\u{1B}[1m"), "bold")
        XCTAssertTrue(styled.contains("38;5;170"), "highlighted keyword")
    }
}
