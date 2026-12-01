import AppKit
import XCTest
@testable import Hashmark

/// Test runs keep their own preferences: the real Hashmark domain is never read or written.
/// The real domain is read here through cfprefsd with /usr/bin/defaults, not through this
/// process's defaults.
final class TestDefaultsTests: XCTestCase {
    /// The real domain's contents (empty if it doesn't exist).
    private func realDomain() throws -> [String: Any] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["export", TestDefaults.realDomain, "-"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { return [:] }
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
    }

    func testStandardDefaultsAreTheTestSuite() throws {
        XCTAssertTrue(TestDefaults.isActive, "a test run isolates its preferences")
        let key = "TestDefaultsProbe-\(UUID().uuidString)"
        UserDefaults.standard.set("probe", forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertEqual(UserDefaults(suiteName: TestDefaults.suiteName)?.string(forKey: key), "probe",
                       "UserDefaults.standard writes to the test suite")
        XCTAssertNil(try realDomain()[key], "and not to the real domain")
    }

    /// Nothing in the real domain is visible to a test run (unless the run set it itself).
    func testTheRealDomainIsNotRead() throws {
        let real = try realDomain()
        let own = UserDefaults(suiteName: TestDefaults.suiteName)?.dictionaryRepresentation() ?? [:]
        for key in real.keys where own[key] == nil && !key.hasPrefix("Apple") && !key.hasPrefix("NS") {
            XCTAssertNil(UserDefaults.standard.persistentDomain(forName: TestDefaults.suiteName)?[key],
                         "\(key) from the real domain is in the test suite")
            XCTAssertNil(UserDefaults.standard.object(forKey: key), "\(key) from the real domain is visible to the test run")
        }
    }

    /// What writes preferences (settings, a document window's frame, split views and toolbar,
    /// the sidebar's tab) leaves the real domain exactly as it was.
    func testTheRealDomainIsNotWritten() throws {
        let before = try realDomain()

        let file = try makeTempDirectory().appendingPathComponent("Prefs.md")
        try "# Prefs\n\nSome text.\n".write(to: file, atomically: true, encoding: .utf8)
        var opened: NSDocument?
        NSDocumentController.shared.openDocument(withContentsOf: file, display: true) { document, _, _ in opened = document }
        XCTAssertTrue(spin(until: { opened != nil }, timeout: 10))
        let controller = try XCTUnwrap((opened as? MarkdownDocument)?.mainController)
        controller.showFiles(nil)
        controller.showOutline(nil)
        AppSettings.focusMode = !AppSettings.focusMode
        AppSettings.focusMode = !AppSettings.focusMode
        controller.window?.setFrame(controller.window!.frame.insetBy(dx: 10, dy: 10), display: true)
        spin(for: 0.5)
        opened?.close()
        UserDefaults.standard.synchronize()
        spin(for: 0.5)

        XCTAssertNotNil(UserDefaults(suiteName: TestDefaults.suiteName)?.object(forKey: "SidebarTab"),
                        "the sidebar's tab went to the test suite")
        let after = try realDomain()
        XCTAssertEqual(NSDictionary(dictionary: before), NSDictionary(dictionary: after),
                       "the real domain changed: \(Set(after.keys).symmetricDifference(before.keys).sorted())")
    }
}
