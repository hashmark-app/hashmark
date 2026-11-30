import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Live reload: append, in-place rewrite, atomic rename, delete + recreate, conflicts
/// (keep mine / use disk + undo), Reduce Motion, cursor and scroll preservation, and
/// reload latency under 150 ms. The scenarios live in `LiveReloadSelfTest` so they can
/// also run without XCTest (HASHMARK_SELFTEST=live-reload).
final class LiveReloadTests: XCTestCase {
    func testLiveReloadScenarios() throws {
        let output = try makeTempDirectory()
        let failures = LiveReloadSelfTest.runAll(output: output)
        XCTAssertEqual(failures, 0, "see the SELFTEST lines in the log")
    }

    func testCommonAffixesNeverSplitSurrogatePairs() {
        let (prefix, suffix) = LiveReloadController.commonAffixes("a😀b" as NSString, "a😃b" as NSString)
        XCTAssertEqual(prefix, 1)
        XCTAssertEqual(suffix, 1)
        XCTAssertEqual(LiveReloadController.lineRange(of: NSRange(location: 4, length: 6), in: "one\ntwo\nthree\n"), 2...3)
        XCTAssertEqual(LiveReloadController.lineRange(of: NSRange(location: 4, length: 0), in: "one\ntwo\n"), 2...2)
    }
}
