import Foundation
import ObjectiveC

/// Preferences for test runs (unit tests, UI tests, the measurement scripts), kept apart from
/// the real Hashmark preferences.
///
/// Tests run the real app, whose preferences domain is its bundle identifier: they used to read
/// the person's settings (a run started on whatever sidebar tab, view mode or theme was left)
/// and write over them. In a test run, `UserDefaults.standard` is instead a separate suite,
/// emptied at every launch, so each run starts from the defaults and the real domain is never
/// read or written. The app's own settings and AppKit's (window frames, split views, the
/// toolbar) all go through `UserDefaults.standard`, so they all land there.
///
/// One exception: open and save panels run in another process, which saves the panel's size
/// (NSNavPanelExpandedSizeFor…) to the app's real domain directly. No test shows one; a test
/// that does would write that key.
enum TestDefaults {
    static let suiteName = "com.toddw.Hashmark.tests"

    /// The real preferences domain (the bundle identifier).
    static let realDomain = "com.toddw.Hashmark"

    private(set) static var isActive = false

    /// Makes `UserDefaults.standard` the test suite. Call first thing in `main`, before AppKit
    /// reads any preference.
    static func isolate() {
        guard !isActive, let store = UserDefaults(suiteName: suiteName) else { return }
        store.removePersistentDomain(forName: suiteName)
        guard let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) else { return }
        let standard: @convention(block) (AnyObject) -> UserDefaults = { _ in store }
        method_setImplementation(method, imp_implementationWithBlock(standard))
        isActive = true
    }
}
