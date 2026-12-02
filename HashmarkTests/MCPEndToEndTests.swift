import AppKit
import PDFKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// `hashmark mcp` for real: the tool inside this app, speaking MCP over standard input and
/// output, checking Mermaid in its own hidden web view, and asking this app to export a PDF and
/// to open a file. Plus the app's side of the export.
final class MCPEndToEndTests: XCTestCase {
    private var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hashmark") }

    private let document = """
    # Tidepool

    The range is $h_{max} - h_{min}$.

    ```mermaid
    graph LR
      Read --> Draw
    ```

    ```mermaid
    graph LR
      A --> --> B (((
    ```
    """

    private func message(_ id: Int, _ method: String, _ params: [String: Any] = [:]) throws -> String {
        let object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }

    /// The tool's result object for a tools/call response.
    private func body(_ response: [String: Any]) throws -> [String: Any] {
        let result = try XCTUnwrap(response["result"] as? [String: Any], "\(response)")
        let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testTheToolServesMCPOverStandardInputAndOutput() throws {
        // export_pdf and open_in_hashmark ask the app.
        try XCTSkipIf(SandboxAccess.isSandboxed, "the hashmark ↔ app channel doesn't work with the sandboxed app yet (paths aren't grants, and a sandboxed app can't reply with userInfo); the command isn't in the App Store app (docs/cli-json.md)")
        let dir = try makeTempDirectory()
        let source = dir.appendingPathComponent("Tidepool.md")
        try Data(document.utf8).write(to: source)
        let pdf = dir.appendingPathComponent("Tidepool.pdf")
        let windowsBefore = NSApp.windows.filter(\.isVisible).count

        let process = Process()
        process.executableURL = tool
        process.arguments = ["mcp"]
        var environment = ProcessInfo.processInfo.environment
        environment["HASHMARK_CLI_NO_ACTIVATE"] = "1" // don't make the test host frontmost
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        var received = Data()
        let lock = NSLock()
        output.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            lock.withLock { received.append(chunk) }
        }
        errors.fileHandleForReading.readabilityHandler = { _ = $0.availableData }
        try process.run()
        let requests = try [
            message(1, "initialize", ["protocolVersion": "2025-06-18"]),
            "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}\n",
            message(2, "tools/list"),
            message(3, "tools/call", ["name": "validate", "arguments": ["path": source.path]]),
            message(4, "tools/call", ["name": "export_pdf", "arguments": ["path": source.path, "output": pdf.path]]),
            message(5, "tools/call", ["name": "open_in_hashmark", "arguments": ["path": source.path]]),
        ].joined()
        input.fileHandleForWriting.write(Data(requests.utf8))
        // The app's side (export, open) runs on this run loop: keep it turning while the tool works.
        let answered = spin(until: { lock.withLock { received.split(separator: 0x0A).count } >= 5 }, timeout: 120)
        try input.fileHandleForWriting.close() // end of input: the server stops
        XCTAssertTrue(spin(until: { !process.isRunning }, timeout: 20), "the server stops at the end of its input")
        output.fileHandleForReading.readabilityHandler = nil
        errors.fileHandleForReading.readabilityHandler = nil
        XCTAssertTrue(answered, String(decoding: lock.withLock { received }, as: UTF8.self))
        XCTAssertEqual(process.terminationStatus, 0)

        let lines = lock.withLock { received }.split(separator: 0x0A)
        let responses = try lines.map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any], "every line is JSON") }
        XCTAssertEqual(responses.map { $0["id"] as? Int }, [1, 2, 3, 4, 5], "in order; the notification isn't answered")

        let tools = try XCTUnwrap((responses[1]["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.count, 8)

        // validate: math is fine, the second diagram doesn't parse (checked by the tool's own web view).
        let validation = try body(responses[2])
        XCTAssertEqual(validation["valid"] as? Bool, false)
        let problems = try XCTUnwrap(validation["problems"] as? [[String: Any]])
        XCTAssertEqual(problems.map { $0["kind"] as? String }, ["mermaid"], "\(problems)")
        XCTAssertEqual(problems.first?["line"] as? Int, 10)
        XCTAssertEqual((validation["checked"] as? [String: Bool])?["mermaid"], true)

        // export_pdf: this app wrote the PDF, without a window.
        let export = try body(responses[3])
        XCTAssertEqual(export["ok"] as? Bool, true, "\(export)")
        let written = try XCTUnwrap(PDFDocument(url: pdf), "a PDF at the output path")
        XCTAssertGreaterThanOrEqual(written.pageCount, 1)
        XCTAssertTrue(written.string?.contains("Tidepool") == true)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["Tidepool.md", "Tidepool.pdf"])

        // open_in_hashmark: this app has the document open.
        XCTAssertEqual(try body(responses[4])["ok"] as? Bool, true)
        let opened = NSDocumentController.shared.documents.first {
            $0.fileURL?.resolvingSymlinksInPath() == source.resolvingSymlinksInPath()
        }
        XCTAssertNotNil(opened)
        opened?.close()
        spin(for: 0.3)
        XCTAssertEqual(NSApp.windows.filter(\.isVisible).count, windowsBefore, "the export left no window behind")
    }

    /// The app's side of export_pdf: File ▸ Export as PDF's output, no window, only the given path.
    func testTheAppExportsAPDFOnRequest() throws {
        // The app writes to a path the tool names; a sandboxed app may only write where the user chose.
        try XCTSkipIf(SandboxAccess.isSandboxed, "the hashmark ↔ app channel doesn't work with the sandboxed app yet (paths aren't grants, and a sandboxed app can't reply with userInfo); the command isn't in the App Store app (docs/cli-json.md)")
        let dir = try makeTempDirectory()
        let source = dir.appendingPathComponent("Notes.md")
        try Data("# Notes\n\nSome $x^2$ math.\n\n```mermaid\ngraph LR\n  A --> B\n```\n".utf8).write(to: source)
        func export(to output: URL, overwrite: Bool = false) -> (done: Bool, error: String?) {
            let token = UUID().uuidString
            var done = false
            var error: String?
            let observer = DistributedNotificationCenter.default().addObserver(
                forName: CLIChannel.acknowledgementName(token: token), object: nil, queue: .main) { note in
                error = note.userInfo?[CLIChannel.Key.error] as? String
                done = true
            }
            defer { DistributedNotificationCenter.default().removeObserver(observer) }
            CLIServer.shared.exportPDF(from: source, to: output, title: nil, overwrite: overwrite, token: token)
            _ = spin(until: { done }, timeout: 60)
            return (done, error)
        }
        let windowsBefore = NSApp.windows.filter(\.isVisible).count
        let pdf = dir.appendingPathComponent("Notes.pdf")
        let first = export(to: pdf)
        XCTAssertTrue(first.done)
        XCTAssertNil(first.error)
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        XCTAssertTrue(document.string?.contains("Notes") == true)
        XCTAssertEqual(NSApp.windows.filter(\.isVisible).count, windowsBefore, "no window")

        let size = try XCTUnwrap(try pdf.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let refused = export(to: pdf)
        XCTAssertEqual(refused.error, "a file is already at the output path")
        XCTAssertEqual(try pdf.resourceValues(forKeys: [.fileSizeKey]).fileSize, size)
        XCTAssertNil(export(to: pdf, overwrite: true).error)
        XCTAssertEqual(export(to: dir.appendingPathComponent("Notes.txt")).error, "the output must be a .pdf file")
        XCTAssertEqual(export(to: dir.appendingPathComponent("none/Notes.pdf")).error, "the folder for the output doesn't exist")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["Notes.md", "Notes.pdf"])
    }

    /// The app's own Mermaid renderer (the one `hashmark mcp` uses) reports a diagram that doesn't parse.
    func testDiagramCheckUsesTheAppsRenderer() async throws {
        let host = MCPServer.Host(checkDiagrams: { sources in
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    MermaidRenderer.shared.render(sources) {
                        var errors: [String: String] = [:]
                        for source in sources {
                            if case .failed(let message)? = DiagramCache.shared.entry(for: source) { errors[source] = message }
                        }
                        continuation.resume(returning: errors)
                    }
                }
            }
        })
        let line = String(decoding: try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": "validate", "arguments": ["markdown": document]],
        ] as [String: Any]), as: UTF8.self)
        let response = await MCPServer.respond(to: line, host: host)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data((response ?? "").utf8)) as? [String: Any])
        let problems = try XCTUnwrap(try body(object)["problems"] as? [[String: Any]])
        XCTAssertEqual(problems.count, 1, "\(problems)")
        XCTAssertEqual(problems.first?["kind"] as? String, "mermaid")
        XCTAssertFalse((problems.first?["message"] as? String ?? "").isEmpty)
    }

    /// `--json` in a terminal: plain text, unwrapped (styling only when asked for).
    func testJSONOutputHasNoTerminalStyling() throws {
        let file = try makeTempDirectory().appendingPathComponent("a.md")
        try Data("# Title\n\nSome **bold** text that is long enough to wrap if a width were applied to it here.\n".utf8).write(to: file)
        let process = Process()
        // `script` gives the tool a terminal for its standard output.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", tool.path, "--json", "cat", file.path]
        let output = Pipe()
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        // The terminal echoes the end of `script`'s own input (^D) first; the tool's output starts at "{".
        var text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
        if let start = text.firstIndex(of: "{") { text = String(text[start...]) }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], text)
        XCTAssertEqual(object["styled"] as? Bool, false)
        XCTAssertTrue(object["width"] is NSNull)
        XCTAssertFalse((object["text"] as? String ?? "").contains("\u{1B}["), "no ANSI codes in JSON")
    }
}
