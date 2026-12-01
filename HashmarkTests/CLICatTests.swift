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
        let link = "\u{1B}[4;38;5;32m"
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
        XCTAssertTrue(styled.contains("38;5;133"), "highlighted keyword")
    }

    /// GitHub alerts (`> [!TIP]` alone on the first line) are labelled callouts, as in the app:
    /// a bar in the alert's color, its icon and title, then its content. Not one: a quote with
    /// more on the marker's line, or an unknown type.
    func testAlertsAreLabelledCallouts() throws {
        let styled = try check("cli-callouts.styled.txt", source: "cli-callouts.md", styled: true, width: 60)
        let plain = try check("cli-callouts.plain.txt", source: "cli-callouts.md", styled: false, width: nil)
        let markers = ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"].map { "> [!\($0)]" }
        XCTAssertFalse(plain.split(separator: "\n").contains { markers.contains(String($0)) }, "no marker line left: \(plain)")
        XCTAssertTrue(plain.contains("> Tip\n> Predictions assume calm weather"), plain)
        XCTAssertTrue(plain.contains("> Warning\n> Two paragraphs:\n>\n> the second one too."), plain)
        XCTAssertTrue(plain.contains("> [!TIP] on the same line is a quote"), "not an alert: text after the marker")
        XCTAssertTrue(plain.contains("> [!HINT]"), "not an alert: unknown type")
        XCTAssertTrue(styled.contains("\u{1B}[1;38;5;28m✦ Tip"), "the title in the alert's color")
        XCTAssertTrue(styled.contains("\u{1B}[38;5;130m│ "), "the bar in the alert's color")
    }

    /// Every color reads on a light and on a dark terminal: at least 3.5:1 contrast against
    /// white and against black (WCAG relative luminance of the xterm 256-color cube).
    func testColorsReadOnLightAndDarkTerminals() {
        func contrast(_ index: Int) -> (white: Double, black: Double) {
            let steps = [0, 95, 135, 175, 215, 255]
            let rgb: [Int]
            if index >= 232 { let v = 8 + (index - 232) * 10; rgb = [v, v, v] } else {
                let i = index - 16
                rgb = [steps[i / 36], steps[(i / 6) % 6], steps[i % 6]]
            }
            let linear = rgb.map { (c: Int) -> Double in
                let v = Double(c) / 255
                return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
            return (1.05 / (luminance + 0.05), (luminance + 0.05) / 0.05)
        }
        let used = Array(TerminalRenderer.headingColors.values) + [TerminalRenderer.codeColor, TerminalRenderer.linkColor,
                   TerminalRenderer.quoteColor] + Array(TerminalRenderer.HighlightedCode.colors.values)
                   + TerminalRenderer.alerts.values.map(\.color)
        for color in Set(used) {
            XCTAssertGreaterThanOrEqual(color, 16, "colors from the fixed 256-color cube, not the theme's 16")
            let c = contrast(color)
            XCTAssertGreaterThanOrEqual(min(c.white, c.black), 3.5, "color \(color): \(c.white) on white, \(c.black) on black")
        }
    }
}
