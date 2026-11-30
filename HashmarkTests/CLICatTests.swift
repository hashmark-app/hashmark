import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// `hashmark cat`: output compared with golden files (HashmarkTests/Fixtures). Regenerate
/// with HASHMARK_UPDATE_GOLDEN=1 after an intended change, and review the diff.
final class CLICatTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")

    private func check(_ name: String, styled: Bool, width: Int?) throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("cli-rich.md"), encoding: .utf8)
        let output = TerminalRenderer.render(source, options: .init(styled: styled, width: width))
        let golden = fixtures.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["HASHMARK_UPDATE_GOLDEN"] == "1" {
            try output.write(to: golden, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(output, try String(contentsOf: golden, encoding: .utf8), "differs from \(name)")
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
