import XCTest
@testable import HashmarkCore

final class SharedSettingsTests: XCTestCase {

    func testTeamPrefixCheck() {
        XCTAssertTrue(SharedSettings.isTeamPrefixed("5JJZ666ZG4.com.toddw.Hashmark"))
        XCTAssertTrue(SharedSettings.isTeamPrefixed("ABCDEFGHIJ.com.example"))
        XCTAssertFalse(SharedSettings.isTeamPrefixed("com.toddw.Hashmark"))
        XCTAssertFalse(SharedSettings.isTeamPrefixed("short.com"))
        XCTAssertFalse(SharedSettings.isTeamPrefixed(""))
        XCTAssertFalse(SharedSettings.isTeamPrefixed("abcdefghij.lowercase"))
    }

    func testDefaultOff() {
        let defaults = makeDefaults()
        let settings = SharedSettings(defaults: defaults)
        XCTAssertFalse(settings.showFrontMatter)
    }

    func testInjectedDefaults() {
        let defaults = makeDefaults()
        let settings = SharedSettings(defaults: defaults)
        settings.showFrontMatter = true
        XCTAssertTrue(settings.showFrontMatter)
        XCTAssertTrue(defaults.bool(forKey: "ShowFrontMatter"))
    }

    func testReadWriteRoundTrip() {
        let defaults = makeDefaults()
        let settings = SharedSettings(defaults: defaults)
        XCTAssertFalse(settings.showFrontMatter)
        settings.showFrontMatter = true
        XCTAssertTrue(settings.showFrontMatter)
        settings.showFrontMatter = false
        XCTAssertFalse(settings.showFrontMatter)
    }

    /// One throwaway suite, emptied before and after each test. A fixed name, so runs reuse one
    /// preferences file instead of leaving one per test behind.
    private func makeDefaults() -> UserDefaults {
        let name = "com.toddw.Hashmark.SharedSettingsTests"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }
}
