import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// The `hashmark` command line: every form parses to the request it means.
final class CLIParsingTests: XCTestCase {
    private func parse(_ args: [String], tty: Bool = true) throws -> CLIInvocation.Command {
        try CLIInvocation.parse(args, standardInputIsTerminal: tty).command
    }

    func testOpenForms() throws {
        XCTAssertEqual(try parse([]), .open(OpenRequest()))
        XCTAssertEqual(try parse(["a.md", "docs"]), .open(OpenRequest(paths: ["a.md", "docs"])))
        XCTAssertEqual(try parse(["--wait", "COMMIT_EDITMSG"]), .open(OpenRequest(paths: ["COMMIT_EDITMSG"], wait: true)))
        XCTAssertEqual(try parse(["-w", "a.md"]), .open(OpenRequest(paths: ["a.md"], wait: true)))
        XCTAssertEqual(try parse(["--", "--wait"]), .open(OpenRequest(paths: ["--wait"])), "after --, names are files")
        XCTAssertEqual(try parse(["--", "cat"]), .open(OpenRequest(paths: ["cat"])))
    }

    func testStandardInput() throws {
        XCTAssertEqual(try parse([], tty: false), .open(OpenRequest(readStandardInput: true)), "piped, no files")
        XCTAssertEqual(try parse(["-"]), .open(OpenRequest(readStandardInput: true)))
        XCTAssertEqual(try parse(["--wait"], tty: false), .open(OpenRequest(readStandardInput: true, wait: true)))
        XCTAssertEqual(try parse(["a.md"], tty: false), .open(OpenRequest(paths: ["a.md"])), "files win over a pipe")
        XCTAssertThrowsError(try parse(["-", "a.md"])) { XCTAssertEqual($0 as? CLIError, .standardInputWithFiles) }
    }

    func testCatForms() throws {
        XCTAssertEqual(try parse(["cat", "a.md"]), .cat(CatRequest(path: "a.md")))
        XCTAssertEqual(try parse(["cat", "--color", "a.md"]), .cat(CatRequest(path: "a.md", color: .always)))
        XCTAssertEqual(try parse(["cat", "--color=never", "a.md"]), .cat(CatRequest(path: "a.md", color: .never)))
        XCTAssertEqual(try parse(["cat", "--no-color", "--width", "60", "a.md"]), .cat(CatRequest(path: "a.md", color: .never, width: 60)))
        XCTAssertEqual(try parse(["cat", "--width=100", "-"]), .cat(CatRequest(path: nil, width: 100)))
        XCTAssertEqual(try parse(["cat"], tty: false), .cat(CatRequest()))
        XCTAssertEqual(try parse(["cat", "--front-matter", "a.md"]), .cat(CatRequest(path: "a.md", frontMatter: true)))
        XCTAssertEqual(try parse(["cat", "--help"]), .help)
        XCTAssertThrowsError(try parse(["cat"])) { XCTAssertEqual($0 as? CLIError, .catNeedsInput) }
        XCTAssertThrowsError(try parse(["cat", "a", "b"])) { XCTAssertEqual($0 as? CLIError, .tooManyFiles) }
        XCTAssertThrowsError(try parse(["cat", "--color=sometimes", "a"])) {
            XCTAssertEqual($0 as? CLIError, .invalidValue(option: "--color", value: "sometimes"))
        }
        XCTAssertThrowsError(try parse(["cat", "--width"])) { XCTAssertEqual($0 as? CLIError, .missingValue("--width")) }
    }

    func testHelpVersionAndUnknownOptions() throws {
        XCTAssertEqual(try parse(["--help"]), .help)
        XCTAssertEqual(try parse(["-h", "a.md"]), .help)
        XCTAssertEqual(try parse(["--version"]), .version)
        XCTAssertThrowsError(try parse(["--json"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--json")) }
    }
}
