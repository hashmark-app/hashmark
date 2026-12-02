import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// The real tool (Hashmark.app/Contents/Helpers/hashmark) run against this app.
final class CLIRoundTripTests: XCTestCase {
    private var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hashmark") }

    override func setUpWithError() throws {
        // Every test here asks the app to open, wait for or create a document through the tool.
        try XCTSkipIf(SandboxAccess.isSandboxed, "the hashmark ↔ app channel doesn't work with the sandboxed app yet (paths aren't grants, and a sandboxed app can't reply with userInfo); the command isn't in the App Store app (docs/cli-json.md)")
    }

    private func run(_ arguments: [String], input: String? = nil, directory: URL? = nil) throws -> Process {
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment["HASHMARK_CLI_NO_ACTIVATE"] = "1" // don't make the test host frontmost
        process.environment = environment
        if let directory { process.currentDirectoryURL = directory }
        let pipe = Pipe()
        process.standardInput = input == nil ? FileHandle.nullDevice : pipe
        try process.run()
        if let input {
            pipe.fileHandleForWriting.write(Data(input.utf8))
            try pipe.fileHandleForWriting.close()
        }
        return process
    }

    private func document(at url: URL) -> MarkdownDocument? {
        NSDocumentController.shared.documents.first {
            $0.fileURL?.resolvingSymlinksInPath().standardizedFileURL == url.resolvingSymlinksInPath().standardizedFileURL
        } as? MarkdownDocument
    }

    func testToolIsInsideTheApp() {
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: tool.path))
    }

    func testWaitReturnsOnlyWhenTheWindowCloses() throws {
        let file = try makeTempDirectory().appendingPathComponent("wait.md")
        try "# Waiting\n".write(to: file, atomically: true, encoding: .utf8)
        let process = try run(["--wait", file.path])
        XCTAssertTrue(spin(until: { self.document(at: file) != nil }, timeout: 20), "opened")
        spin(for: 1.0)
        XCTAssertTrue(process.isRunning, "still waiting while the window is open")
        document(at: file)?.close()
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 10), "returned when the window closed")
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testWithoutWaitReturnsAtOnce() throws {
        let file = try makeTempDirectory().appendingPathComponent("nowait.md")
        try "# No wait\n".write(to: file, atomically: true, encoding: .utf8)
        let process = try run([file.path])
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 20))
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertNotNil(document(at: file))
        document(at: file)?.close()
    }

    func testPipedInputOpensAnUntitledDocument() throws {
        let marker = "Piped in \(UUID().uuidString)"
        let spooledBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: CLIChannel.spoolDirectory.path)) ?? [])
        let process = try run([], input: "# From a pipe\n\n\(marker)\n")
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 20))
        XCTAssertEqual(process.terminationStatus, 0)
        let document = NSDocumentController.shared.documents.compactMap { $0 as? MarkdownDocument }.first { $0.text.contains(marker) }
        XCTAssertNotNil(document, "an untitled document with the piped text")
        XCTAssertNil(document?.fileURL, "untitled")
        let spooledAfter = Set((try? FileManager.default.contentsOfDirectory(atPath: CLIChannel.spoolDirectory.path)) ?? [])
        XCTAssertTrue(spooledAfter.subtracting(spooledBefore).isEmpty, "the spooled input is deleted once read")
        document?.updateChangeCount(.changeCleared)
        document?.close()
    }

    func testFolderOpensItsReadme() throws {
        let folder = try makeTempDirectory().appendingPathComponent("Project")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Project readme\n".write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let process = try run(["."], directory: folder)
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 20))
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertNotNil(document(at: folder.appendingPathComponent("README.md")))
        document(at: folder.appendingPathComponent("README.md"))?.close()
    }

    func testMissingFileFailsWithoutOpeningAnything() throws {
        let process = try run(["/nonexistent/\(UUID().uuidString).md"])
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 10))
        XCTAssertEqual(process.terminationStatus, 66)
    }

    /// End to end: `git commit` with `hashmark --wait` as git's editor.
    func testGitCommitWithHashmarkAsTheEditor() throws {
        let repo = try makeTempDirectory().appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: [String], editor: String? = nil) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = args
            process.currentDirectoryURL = repo
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_AUTHOR_NAME"] = "Test"; environment["GIT_AUTHOR_EMAIL"] = "test@example.invalid"
            environment["GIT_COMMITTER_NAME"] = "Test"; environment["GIT_COMMITTER_EMAIL"] = "test@example.invalid"
            if let editor { environment["GIT_EDITOR"] = editor }
            environment["HASHMARK_CLI_NO_ACTIVATE"] = "1"
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            let errors = repo.appendingPathComponent("../git-\(args.first ?? "")-stderr.txt")
            FileManager.default.createFile(atPath: errors.path, contents: nil)
            process.standardError = try FileHandle(forWritingTo: errors)
            try process.run()
            return process
        }
        for args in [["init", "-q"], ["config", "commit.gpgsign", "false"]] {
            let p = try git(args); p.waitUntilExit()
        }
        try "hello\n".write(to: repo.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        let add = try git(["add", "file.txt"]); add.waitUntilExit()

        let commit = try git(["commit"], editor: "'\(tool.path)' --wait")
        let message = repo.appendingPathComponent(".git/COMMIT_EDITMSG")
        XCTAssertTrue(spin(until: { self.document(at: message) != nil }, timeout: 20), "git opened COMMIT_EDITMSG in Hashmark")
        let document = try XCTUnwrap(self.document(at: message))
        XCTAssertTrue(commit.isRunning, "git waits for the editor")
        // Type the message, save, close the window.
        let controller = try XCTUnwrap(document.mainController)
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        controller.textView.insertText("Commit message from Hashmark\n", replacementRange: NSRange(location: 0, length: 0))
        var saved = false
        document.save(to: message, ofType: document.fileType ?? "net.daringfireball.markdown", for: .saveOperation) { _ in saved = true }
        XCTAssertTrue(spin(until: { saved }, timeout: 10))
        let listing = (try? FileManager.default.contentsOfDirectory(atPath: repo.appendingPathComponent(".git").path)) ?? []
        XCTAssertTrue(FileManager.default.fileExists(atPath: message.path), "after save, .git has: \(listing.sorted()) fileURL=\(document.fileURL?.path ?? "nil") type=\(document.fileType ?? "nil")")
        document.close()
        XCTAssertTrue(spin(until: { !commit.isRunning }, timeout: 20), "git continued once the window closed")
        XCTAssertEqual(commit.terminationStatus, 0,
                       (try? String(contentsOf: repo.appendingPathComponent("../git-commit-stderr.txt"), encoding: .utf8)) ?? "")

        let log = Process()
        log.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        log.arguments = ["log", "-1", "--format=%s"]
        log.currentDirectoryURL = repo
        let out = Pipe()
        log.standardOutput = out
        try log.run()
        log.waitUntilExit()
        XCTAssertEqual(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines), "Commit message from Hashmark")
        XCTAssertTrue(FileManager.default.fileExists(atPath: message.path), "saved under its own name (no extension added)")
    }
}
