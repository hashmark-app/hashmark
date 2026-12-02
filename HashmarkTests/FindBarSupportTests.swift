import XCTest
@testable import Hashmark

/// The find bars search incrementally except on macOS 27.0 and 27.1, where AppKit's incremental
/// find bar doesn't select the match on Find Next (FindBarSupport).
final class FindBarSupportTests: XCTestCase {
    private func version(_ major: Int, _ minor: Int, _ patch: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    func testIncrementalExceptOnMacOS27Point0And27Point1() {
        XCTAssertFalse(FindBarSupport.searchesIncrementally(on: version(27, 0, 1)))
        XCTAssertFalse(FindBarSupport.searchesIncrementally(on: version(27, 1)))
        XCTAssertTrue(FindBarSupport.searchesIncrementally(on: version(27, 2)))
        XCTAssertTrue(FindBarSupport.searchesIncrementally(on: version(27, 2, 1)))
        XCTAssertTrue(FindBarSupport.searchesIncrementally(on: version(26, 4)))
        XCTAssertTrue(FindBarSupport.searchesIncrementally(on: version(14, 0)))
    }

    func testTheEditorFollowsIt() {
        let (_, textView) = MarkdownTextView.makeScrollable(font: .systemFont(ofSize: 13))
        XCTAssertEqual(textView.isIncrementalSearchingEnabled, FindBarSupport.searchesIncrementally)
    }
}
