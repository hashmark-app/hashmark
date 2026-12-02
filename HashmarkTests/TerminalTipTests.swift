import XCTest
@testable import Hashmark

/// The empty-window terminal tip: shown only before any file or text, hidden for good once closed.
final class TerminalTipTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "TerminalTipTests-\(UUID().uuidString)"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testClosingTheTipHidesItForGood() {
        XCTAssertFalse(TerminalTip.isDismissed(in: defaults))
        XCTAssertTrue(TerminalTip.shows(hasFile: false, isEmpty: true, defaults: defaults, installed: false))
        TerminalTip.dismiss(in: defaults)
        XCTAssertTrue(TerminalTip.isDismissed(in: defaults))
        XCTAssertFalse(TerminalTip.shows(hasFile: false, isEmpty: true, defaults: defaults, installed: false))
        // A later launch reads the same flag.
        XCTAssertTrue(UserDefaults(suiteName: suite)!.bool(forKey: TerminalTip.dismissedKey))
    }

    func testOnlyAnEmptyWindowWithoutAFileShowsIt() {
        XCTAssertFalse(TerminalTip.shows(hasFile: true, isEmpty: true, defaults: defaults, installed: false))
        XCTAssertFalse(TerminalTip.shows(hasFile: false, isEmpty: false, defaults: defaults, installed: false))
        XCTAssertEqual(TerminalTip.url.absoluteString, "https://hashmarkmd.com/cli")
    }

    func testNotShownOnceThisCopysCommandIsInstalled() {
        XCTAssertFalse(TerminalTip.shows(hasFile: false, isEmpty: true, defaults: defaults, installed: true))
        XCTAssertFalse(TerminalTip.isDismissed(in: defaults), "installing isn't closing it")
    }
}
