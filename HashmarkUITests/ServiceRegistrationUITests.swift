import XCTest

/// The selection services are registered with the system. `pbs` is the Services
/// daemon's listing; the menu itself only appears in other apps after they rebuild it.
final class ServiceRegistrationUITests: XCTestCase {
    func testServicesAreListedByTheServicesDaemon() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15) || app.menuBars.firstMatch.waitForExistence(timeout: 5))
        addTeardownBlock { app.terminate() }

        let pbs = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
        let process = Process()
        process.executableURL = pbs
        process.arguments = ["-dump_pboard"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        for message in ["newMarkdownNoteFromSelection", "copyAsRichText", "convertToMarkdown"] {
            XCTAssertTrue(listing.contains(message), "\(message) missing from pbs listing:\n\(listing.prefix(2000))")
        }
    }
}
