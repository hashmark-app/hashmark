import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// The `hashmark` command line: every form parses to the request it means.
final class CLIParsingTests: XCTestCase {
    private func parse(_ args: [String], tty: Bool = true) throws -> CLIInvocation.Command {
        try CLIInvocation.parse(args, standardInputIsTerminal: tty).command
    }

    private func invocation(_ args: [String], tty: Bool = true) throws -> CLIInvocation {
        try CLIInvocation.parse(args, standardInputIsTerminal: tty)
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
        XCTAssertThrowsError(try parse(["cat", "a", "b"])) { XCTAssertEqual($0 as? CLIError, .tooManyFiles(command: "cat")) }
        XCTAssertThrowsError(try parse(["cat", "--color=sometimes", "a"])) {
            XCTAssertEqual($0 as? CLIError, .invalidValue(option: "--color", value: "sometimes"))
        }
        XCTAssertThrowsError(try parse(["cat", "--width"])) { XCTAssertEqual($0 as? CLIError, .missingValue("--width")) }
    }

    func testHelpVersionAndUnknownOptions() throws {
        XCTAssertEqual(try parse(["--help"]), .help)
        XCTAssertEqual(try parse(["-h", "a.md"]), .help)
        XCTAssertEqual(try parse(["--version"]), .version)
        XCTAssertEqual(try parse(["--json"]), .open(OpenRequest()), "--json with no files is still an open")
        XCTAssertTrue(try invocation(["--json"]).json)
        XCTAssertThrowsError(try parse(["cat", "--json", "a.md"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--json")) }
    }

    func testJSONFlag() throws {
        XCTAssertEqual(try invocation(["--json", "cat", "a.md"]),
                       CLIInvocation(command: .cat(CatRequest(path: "a.md")), json: true))
        XCTAssertEqual(try invocation(["--json", "--wait", "a.md"]),
                       CLIInvocation(command: .open(OpenRequest(paths: ["a.md"], wait: true)), json: true))
        XCTAssertEqual(try invocation(["--json", "--help"]).command, .help)
        XCTAssertTrue(try invocation(["--json", "--version"]).json)
        XCTAssertThrowsError(try parse(["--json", "--nope"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--nope")) }
    }

    func testReadOnlySubcommands() throws {
        XCTAssertEqual(try parse(["headings", "a.md"]), .headings(DocumentRequest(path: "a.md")))
        XCTAssertEqual(try parse(["headings", "-"]), .headings(DocumentRequest()))
        XCTAssertThrowsError(try parse(["headings", "--front-matter", "a.md"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--front-matter")) }
        XCTAssertEqual(try parse(["stats"], tty: false), .stats(DocumentRequest()))
        XCTAssertEqual(try parse(["html", "--page", "--front-matter", "a.md"]),
                       .html(HTMLRequest(path: "a.md", frontMatter: true, page: true)))
        XCTAssertEqual(try parse(["mcp"]), .mcp)
        XCTAssertEqual(try invocation(["--json", "mcp"]).json, true)
        XCTAssertThrowsError(try parse(["headings"])) { XCTAssertEqual($0 as? CLIError, .documentNeedsInput) }
        XCTAssertThrowsError(try parse(["stats", "a", "b"])) { XCTAssertEqual($0 as? CLIError, .tooManyFiles(command: "stats")) }
        XCTAssertThrowsError(try parse(["html", "--width", "40", "a.md"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--width")) }
        XCTAssertThrowsError(try parse(["mcp", "--write"])) { XCTAssertEqual($0 as? CLIError, .unknownOption("--write")) }
    }
}
