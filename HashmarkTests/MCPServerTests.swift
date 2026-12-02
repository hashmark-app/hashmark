import XCTest
@testable import HashmarkCore

/// `hashmark mcp`: JSON-RPC over a string, no process. The app-dependent parts (Mermaid, PDF,
/// opening) are stand-ins here; `MCPEndToEndTests` runs the real tool against the real app.
final class MCPServerTests: XCTestCase {
    /// The response to one message (nil: none, as for a notification).
    private func send(_ object: [String: Any], host: MCPServer.Host = .init()) async throws -> [String: Any]? {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        guard let response = await MCPServer.respond(to: line, host: host) else { return nil }
        XCTAssertTrue(response.hasSuffix("\n"))
        XCTAssertFalse(response.dropLast().contains("\n"), "one line per message")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any])
    }

    /// The response to a request (there must be one).
    private func request(_ object: [String: Any], host: MCPServer.Host = .init()) async throws -> [String: Any] {
        let response = try await send(object, host: host)
        return try XCTUnwrap(response, "no response to \(object)")
    }

    /// Calls a tool: its result object, and whether it was an error.
    private func call(_ name: String, _ arguments: [String: Any], host: MCPServer.Host = .init()) async throws -> (body: [String: Any], isError: Bool) {
        let response = try await request(["jsonrpc": "2.0", "id": 9, "method": "tools/call",
                                          "params": ["name": name, "arguments": arguments]], host: host)
        let result = try XCTUnwrap(response["result"] as? [String: Any], "\(response)")
        let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let isError = try XCTUnwrap(result["isError"] as? Bool)
        XCTAssertEqual(body["ok"] as? Bool, !isError, "ok matches isError")
        return (body, isError)
    }

    private func errorCode(_ body: [String: Any]) -> String? { (body["error"] as? [String: Any])?["code"] as? String }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-mcp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Protocol

    func testInitializeNegotiatesTheProtocolVersion() async throws {
        let response = try await request(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05"]])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2024-11-05", "a version we speak: the client's")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "hashmark")
        XCTAssertTrue((result["instructions"] as? String ?? "").contains("No tool uses the network"))
        let future = try await request(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "2099-01-01"]])
        XCTAssertEqual((future["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.supportedProtocolVersions[0])
    }

    func testToolListIsStableAndDescribesEachTool() async throws {
        let response = try await request(["jsonrpc": "2.0", "id": "list", "method": "tools/list"])
        XCTAssertEqual(response["id"] as? String, "list")
        let tools = try XCTUnwrap((response["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.map { $0["name"] as? String }, ["render_markdown", "render_html", "outline", "stats", "validate",
                                                           "export_html", "export_pdf", "open_in_hashmark"])
        for tool in tools {
            let name = tool["name"] as? String ?? ""
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["type"] as? String, "object", name)
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false, name)
            XCTAssertFalse((tool["description"] as? String ?? "").isEmpty, name)
            let annotations = try XCTUnwrap(tool["annotations"] as? [String: Any], name)
            XCTAssertEqual(annotations["openWorldHint"] as? Bool, false, "\(name): no network")
            XCTAssertEqual(annotations["destructiveHint"] as? Bool, false, name)
            XCTAssertEqual(annotations["readOnlyHint"] as? Bool, !name.hasPrefix("export_"), name)
        }
        let exportPDF = try XCTUnwrap(tools.first { $0["name"] as? String == "export_pdf" })
        XCTAssertEqual((exportPDF["inputSchema"] as? [String: Any])?["required"] as? [String], ["output"])
    }

    func testNotificationsAreNeverAnsweredOrRun() async throws {
        var opened = 0
        let host = MCPServer.Host(open: { _ in opened += 1 })
        let file = try folder().appendingPathComponent("a.md")
        try Data("# A".utf8).write(to: file)
        let initialized = try await send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(initialized)
        let asNotification = try await send(["jsonrpc": "2.0", "method": "tools/call",
                                             "params": ["name": "open_in_hashmark", "arguments": ["path": file.path]]], host: host)
        XCTAssertNil(asNotification, "a request without an id is a notification: no answer")
        XCTAssertEqual(opened, 0, "and it isn't run")
        let blank = await MCPServer.respond(to: "  \r\n")
        XCTAssertNil(blank)
    }

    func testProtocolErrors() async throws {
        let parseLine = await MCPServer.respond(to: "{")
        let parse = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data((parseLine ?? "").utf8)) as? [String: Any])
        XCTAssertEqual((parse["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertTrue(parse["id"] is NSNull)

        let unknownMethod = try await request(["jsonrpc": "2.0", "id": 7, "method": "resources/list"])
        XCTAssertEqual((unknownMethod["error"] as? [String: Any])?["code"] as? Int, -32601)

        let unknownTool = try await request(["jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": ["name": "rm_rf"]])
        XCTAssertEqual((unknownTool["error"] as? [String: Any])?["code"] as? Int, -32602, "an unknown tool is invalid params, not a tool result")
        XCTAssertNil(unknownTool["result"])

        let noVersion = try await request(["id": 9, "method": "ping"])
        XCTAssertEqual((noVersion["error"] as? [String: Any])?["code"] as? Int, -32600)

        let ping = try await request(["jsonrpc": "2.0", "id": 10, "method": "ping"])
        XCTAssertEqual((ping["result"] as? [String: Any])?.count, 0)
    }

    func testLinesArriveWholeWhateverTheChunks() async throws {
        let pipe = Pipe()
        let stream = MCPServer.lines(of: pipe.fileHandleForReading)
        let big = String(repeating: "x", count: 300_000)
        pipe.fileHandleForWriting.write(Data("{\"a\":1}\r\n{\"b\":\"".utf8))
        pipe.fileHandleForWriting.write(Data((big + "\"}\n").utf8))
        pipe.fileHandleForWriting.write(Data("last".utf8))
        pipe.fileHandleForWriting.closeFile()
        var lines: [String] = []
        for await line in stream { lines.append(line) }
        XCTAssertEqual(lines, ["{\"a\":1}", "{\"b\":\"\(big)\"}", "last"])
    }

    // MARK: Reading tools

    func testOutlineAndStatsAreTheAppsOwn() async throws {
        let markdown = "# One\n\nTwo [words](https://example.com/long/target).\n\n## Two\n"
        let outline = try await call("outline", ["markdown": markdown])
        XCTAssertEqual((outline.body["headings"] as? [[String: Any]])?.map { $0["title"] as? String }, ["One", "Two"])
        XCTAssertEqual((outline.body["headings"] as? [[String: Any]])?.map { $0["line"] as? Int }, [1, 5])
        let stats = try await call("stats", ["markdown": markdown])
        XCTAssertEqual(stats.body["words"] as? Int, TextStatistics.compute(markdown).words, "the status bar's rule (TextStatistics)")
        XCTAssertEqual(stats.body["words"] as? Int, 4, "One, Two, words, Two: the link's target isn't a word")
        XCTAssertEqual(stats.body["reading_minutes"] as? Int, 1)
        XCTAssertEqual(stats.body["words_per_minute"] as? Int, 230)
    }

    func testRenderHTMLIsSanitizedAndThePageIsSelfContained() async throws {
        let markdown = "<script>alert(1)</script>\n# Hi $x^2$\n\n<img src=x onerror=alert(1)>\n"
        let fragment = try await call("render_html", ["markdown": markdown])
        let html = try XCTUnwrap(fragment.body["html"] as? String)
        XCTAssertFalse(html.contains("<script") || html.contains("onerror"))
        let page = try await call("render_html", ["markdown": markdown, "page": true, "title": "T"])
        let pageHTML = try XCTUnwrap(page.body["html"] as? String)
        XCTAssertTrue(pageHTML.contains("connect-src &#39;none&#39;"))
        XCTAssertTrue(pageHTML.contains("font-src data:"), "math fonts are inside the page")
        XCTAssertFalse(pageHTML.contains("md-preview:"), "nothing from the app's private scheme")
        XCTAssertTrue(pageHTML.contains("<title>T</title>"))
    }

    func testRenderMarkdownMatchesCat() async throws {
        let markdown = "# Hi\n\n- [x] Done\n"
        let rendered = try await call("render_markdown", ["markdown": markdown, "width": 40])
        XCTAssertEqual(rendered.body["text"] as? String, CLIDocument.terminalText(markdown, styled: false, width: 40, frontMatter: false))
        XCTAssertEqual(rendered.body["styled"] as? Bool, false)
        XCTAssertEqual(rendered.body["width"] as? Int, 40)
    }

    func testArgumentErrorsHaveStableCodes() async throws {
        let dir = try folder()
        let cases: [([String: Any], String, String)] = [
            ([:], "stats", "invalid_arguments"),
            (["markdown": "# A", "path": "x.md"], "stats", "invalid_arguments"),
            (["path": dir.appendingPathComponent("missing.md").path], "stats", "no_input"),
            (["path": dir.path], "stats", "no_input"),
            (["markdown": "# A", "colour": true], "stats", "invalid_arguments"),
            (["markdown": "# A", "width": "80"], "render_markdown", "invalid_arguments"),
            (["markdown": "# A", "width": 12], "render_markdown", "invalid_arguments"),
            (["markdown": "# A", "styled": 1], "render_markdown", "invalid_arguments"),
            (["markdown": 42], "outline", "invalid_arguments"),
        ]
        for (arguments, tool, code) in cases {
            let result = try await call(tool, arguments)
            XCTAssertTrue(result.isError, "\(tool) \(arguments)")
            XCTAssertEqual(errorCode(result.body), code, "\(tool) \(arguments)")
        }
        let binary = dir.appendingPathComponent("bad.md")
        try Data([0xFF, 0xFE, 0x41]).write(to: binary) // UTF-16 with half a character: not text
        let notText = try await call("stats", ["path": binary.path])
        XCTAssertEqual(errorCode(notText.body), "not_text")
    }

    func testReadingAPathDoesNotChangeIt() async throws {
        let file = try folder().appendingPathComponent("note.md")
        try Data("# From disk\n\nOne two.\n".utf8).write(to: file)
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        for tool in ["render_markdown", "render_html", "outline", "stats", "validate"] {
            let result = try await call(tool, ["path": file.path])
            XCTAssertFalse(result.isError, tool)
        }
        XCTAssertEqual(try Data(contentsOf: file), Data("# From disk\n\nOne two.\n".utf8))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["note.md"], "nothing written beside it")
    }

    // MARK: validate

    func testValidateFindsEachKindOfProblem() async throws {
        let dir = try folder()
        try Data("png".utf8).write(to: dir.appendingPathComponent("here.png"))
        try Data("# Other".utf8).write(to: dir.appendingPathComponent("other.md"))
        let markdown = """
        # Good heading

        Math that works: $x^2$. Math that doesn't: $\\frac{1}{$.

        | a | b |
        | --- | --- | --- |
        | 1 | 2 |

        | name | size |
        | --- | --- |
        | one | 1 | extra |
        | two |

        | looks | like |
        | a | table |

        [fine](#good-heading) [nowhere](#no-such-heading) [other](other.md#x) [gone](missing.md)
        ![here](here.png) ![lost](images/lost.png) [web](https://example.com/x) [mail](mailto:a@example.com)

        ```mermaid
        graph LR
          A --> B
        ```

        ```mermaid
        not a diagram at all
        ```

        ```
        | 1 | 2 |
        | not | a table, it's code |
        ```
        """
        let file = dir.appendingPathComponent("doc.md")
        try Data(markdown.utf8).write(to: file)
        var checked: [String] = []
        let host = MCPServer.Host(checkDiagrams: { sources in
            checked = sources
            return sources.filter { $0.contains("not a diagram") }.reduce(into: [:]) { $0[$1] = "Parse error on line 1" }
        })
        let result = try await call("validate", ["path": file.path], host: host)
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.body["valid"] as? Bool, false)
        let problems = try XCTUnwrap(result.body["problems"] as? [[String: Any]])
        let found = problems.map { "\($0["kind"] as? String ?? "?")@\($0["line"] as? Int ?? 0)" }
        XCTAssertEqual(found, ["math@3", "table@5", "table@11", "table@12", "table@14", "anchor@17", "link@17",
                               "link@18", "mermaid@25"], problems.map { "\($0)" }.joined(separator: "\n"))
        let messages = problems.map { $0["message"] as? String ?? "" }
        XCTAssertTrue(messages.contains { $0.contains("missing.md") })
        XCTAssertTrue(messages.contains { $0.contains("images/lost.png") })
        XCTAssertTrue(messages.contains { $0.contains("#no-such-heading") })
        XCTAssertTrue(messages.contains { $0.contains("Parse error") })
        XCTAssertEqual(checked.count, 2, "both diagrams checked, none of the code block")
        XCTAssertEqual(result.body["checked"] as? [String: Bool],
                       ["math": true, "tables": true, "anchors": true, "links": true, "mermaid": true])
    }

    func testValidateAGoodDocumentAndWhatItCouldNotCheck() async throws {
        let good = "# Title\n\nSee [below](#more) and $a+b$.\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n## More\n\n```mermaid\ngraph LR\n A-->B\n```\n"
        let checked = try await call("validate", ["markdown": good], host: .init(checkDiagrams: { _ in [:] }))
        XCTAssertEqual(checked.body["valid"] as? Bool, true, "\(checked.body)")
        XCTAssertEqual((checked.body["problems"] as? [Any])?.count, 0)
        // Text without a file: relative links can't be resolved; without the app, diagrams can't be parsed.
        let unchecked = try await call("validate", ["markdown": good + "\n[x](nowhere.md)\n"])
        XCTAssertEqual(unchecked.body["valid"] as? Bool, true)
        XCTAssertEqual(unchecked.body["checked"] as? [String: Bool],
                       ["math": true, "tables": true, "anchors": true, "links": false, "mermaid": false])
    }

    // MARK: Exports and opening

    func testExportHTMLWritesOnlyTheGivenPath() async throws {
        let dir = try folder()
        let output = dir.appendingPathComponent("out.html")
        let markdown = "# Report\n\n$e^{i\\pi}$\n"
        let result = try await call("export_html", ["markdown": markdown, "output": output.path, "title": "Report"])
        XCTAssertFalse(result.isError, "\(result.body)")
        XCTAssertEqual(result.body["path"] as? String, output.path)
        let written = try String(contentsOf: output, encoding: .utf8)
        XCTAssertEqual(written, HTMLExport.page(markdown: markdown, title: "Report"), "File ▸ Export as HTML's page")
        XCTAssertEqual(result.body["bytes"] as? Int, written.utf8.count)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["out.html"], "only the output")

        try Data("keep me".utf8).write(to: output)
        let exists = try await call("export_html", ["markdown": markdown, "output": output.path])
        XCTAssertEqual(errorCode(exists.body), "output_exists")
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "keep me", "never replaced unasked")
        let replaced = try await call("export_html", ["markdown": markdown, "output": output.path, "overwrite": true])
        XCTAssertFalse(replaced.isError)
        XCTAssertNotEqual(try String(contentsOf: output, encoding: .utf8), "keep me")

        let cases: [([String: Any], String)] = [
            (["markdown": markdown], "invalid_arguments"),                                                         // no output
            (["markdown": markdown, "output": dir.appendingPathComponent("out.txt").path], "invalid_arguments"),  // not .html
            (["markdown": markdown, "output": dir.appendingPathComponent("no/such/folder/out.html").path], "invalid_arguments"),
        ]
        for (arguments, code) in cases {
            let result = try await call("export_html", arguments)
            XCTAssertEqual(errorCode(result.body), code, "\(arguments)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("out.txt").path))
    }

    func testExportPDFGoesToTheAppWithTheCheckedOutput() async throws {
        let dir = try folder()
        let source = dir.appendingPathComponent("doc.md")
        try Data("# Doc\n".utf8).write(to: source)
        var received: [(input: MCPServer.DocumentInput, output: URL, title: String?, overwrite: Bool)] = []
        let host = MCPServer.Host(exportPDF: { input, output, title, overwrite in
            received.append((input, output, title, overwrite))
            try Data("%PDF-1.7 stand-in".utf8).write(to: output)
        })
        let output = dir.appendingPathComponent("doc.pdf")
        let fromFile = try await call("export_pdf", ["path": source.path, "output": output.path], host: host)
        XCTAssertFalse(fromFile.isError, "\(fromFile.body)")
        XCTAssertEqual(fromFile.body["path"] as? String, output.path)
        XCTAssertEqual(received.last?.input, .file(source.standardizedFileURL))
        XCTAssertEqual(received.last?.overwrite, false)

        let exists = try await call("export_pdf", ["markdown": "# X", "output": output.path], host: host)
        XCTAssertEqual(errorCode(exists.body), "output_exists")
        XCTAssertEqual(received.count, 1, "the app isn't asked when the output is refused")
        _ = try await call("export_pdf", ["markdown": "# X", "output": output.path, "overwrite": true, "title": "X"], host: host)
        XCTAssertEqual(received.last?.input, .text("# X"))
        XCTAssertEqual(received.last?.title, "X")
        XCTAssertEqual(received.last?.overwrite, true)

        let selfOutput = try await call("export_pdf", ["path": source.path, "output": source.path], host: host)
        XCTAssertEqual(errorCode(selfOutput.body), "invalid_arguments")
        let noApp = try await call("export_pdf", ["markdown": "# X", "output": dir.appendingPathComponent("b.pdf").path])
        XCTAssertEqual(errorCode(noApp.body), "unavailable")
        let failing = MCPServer.Host(exportPDF: { _, _, _, _ in throw CocoaError(.fileWriteNoPermission) })
        let failed = try await call("export_pdf", ["markdown": "# X", "output": dir.appendingPathComponent("c.pdf").path], host: failing)
        XCTAssertEqual(errorCode(failed.body), "export_failed")
    }

    func testOpenInHashmark() async throws {
        let file = try folder().appendingPathComponent("open me.md")
        try Data("# Open".utf8).write(to: file)
        var opened: [URL] = []
        let host = MCPServer.Host(open: { opened.append($0) })
        let result = try await call("open_in_hashmark", ["path": file.path], host: host)
        XCTAssertFalse(result.isError)
        XCTAssertEqual(opened, [file.standardizedFileURL])
        let missing = try await call("open_in_hashmark", ["path": file.path + ".gone"], host: host)
        XCTAssertEqual(errorCode(missing.body), "no_input")
        XCTAssertEqual(opened.count, 1)
        let noApp = try await call("open_in_hashmark", ["path": file.path])
        XCTAssertEqual(errorCode(noApp.body), "unavailable")
    }
}
