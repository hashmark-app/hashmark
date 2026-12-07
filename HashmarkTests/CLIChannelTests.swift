import XCTest
@testable import HashmarkCore

/// Whether a launch opens an untitled document, given the process environment.
final class CLIChannelTests: XCTestCase {
    func testAPlainLaunchOpensAnUntitledDocument() {
        XCTAssertTrue(CLIChannel.shouldOpenUntitledFile(environment: [:]))
    }

    func testACLILaunchDoesNotOpenAnUntitledDocument() {
        XCTAssertFalse(CLIChannel.shouldOpenUntitledFile(environment: [CLIChannel.cliLaunchVariable: "1"]))
        XCTAssertFalse(CLIChannel.shouldOpenUntitledFile(environment: [CLIChannel.backgroundLaunchVariable: "1"]))
    }

    func testATestHostOpeningAFileDoesNotOpenAnUntitledDocument() {
        XCTAssertFalse(CLIChannel.shouldOpenUntitledFile(environment: ["MDR_OPEN_FILE": "/tmp/doc.md"]))
        XCTAssertFalse(CLIChannel.shouldOpenUntitledFile(environment: ["HASHMARK_SELFTEST": "live-reload"]))
    }
}
