import XCTest
@testable import HashmarkCore

/// `hashmark mcp`: JSON-RPC over a string, no process and no network. Tools are read-only.
final class MCPServerTests: XCTestCase {
    private func respond(_ object: [String: Any]) throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: object)
        let line = String(decoding: data, as: UTF8.self)
        let response = try XCTUnwrap(MCPServer.respond(to: line))
        let parsed = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any]
        return try XCTUnwrap(parsed)
    }

    private func toolText(_ result: [String: Any]) throws -> [String: Any] {
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        return try XCTUnwrap(object)
    }

    func testInitializeAdvertisesToolsAndNoNetwork() throws {
        let response = try respond(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [:]])
        XCTAssertEqual(response["id"] as? Int, 1)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2024-11-05")
        let info = try XCTUnwrap(result["serverInfo"] as? [String: Any])
        XCTAssertEqual(info["name"] as? String, "hashmark")
        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertTrue(instructions.contains("do not write"))
        XCTAssertTrue(instructions.contains("network"))
        XCTAssertEqual(MCPServer.tools.map(\.name), ["render_markdown", "render_html", "outline", "stats", "validate"])
    }

    func testToolsListMatchesTheServer() throws {
        let response = try respond(["jsonrpc": "2.0", "id": "abc", "method": "tools/list"])
        XCTAssertEqual(response["id"] as? String, "abc")
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let tools = try XCTUnwrap(result["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.map { $0["name"] as? String }, MCPServer.tools.map(\.name))
        for tool in tools {
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["type"] as? String, "object")
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        }
    }

    func testOutlineStatsAndValidate() throws {
        let markdown = "# One\n\nTwo words.\n\n## Two\n"
        for name in ["outline", "stats", "validate"] {
            let response = try respond([
                "jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": ["name": name, "arguments": ["markdown": markdown]],
            ])
            let result = try XCTUnwrap(response["result"] as? [String: Any])
            XCTAssertEqual(result["isError"] as? Bool, false, name)
            let body = try toolText(result)
            XCTAssertEqual(body["ok"] as? Bool, true, name)
            if name == "outline" {
                let headings = try XCTUnwrap(body["headings"] as? [[String: Any]])
                XCTAssertEqual(headings.map { $0["title"] as? String }, ["One", "Two"])
            }
            if name == "stats" {
                XCTAssertEqual(body["words"] as? Int, 4)
                XCTAssertEqual(body["words_per_minute"] as? Int, 230)
            }
            if name == "validate" {
                XCTAssertEqual(body["valid"] as? Bool, true)
                XCTAssertEqual(body["headings"] as? Int, 2)
            }
        }
    }

    func testRenderHTMLStripsScripts() throws {
        let response = try respond([
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "render_html", "arguments": ["markdown": "<script>x</script>\n# Hi\n", "page": true]],
        ])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let body = try toolText(result)
        let html = try XCTUnwrap(body["html"] as? String)
        XCTAssertEqual(body["page"] as? Bool, true)
        XCTAssertFalse(html.contains("<script"))
        XCTAssertTrue(html.contains("connect-src &#39;none&#39;"), html)
    }

    func testRenderMarkdownMatchesCat() throws {
        let markdown = "# Hi\n\n- [x] Done\n"
        let response = try respond([
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": ["name": "render_markdown", "arguments": ["markdown": markdown, "width": 40]],
        ])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let body = try toolText(result)
        let text = try XCTUnwrap(body["text"] as? String)
        XCTAssertEqual(text, CLIDocument.terminalText(markdown, styled: false, width: 40, frontMatter: false))
        XCTAssertEqual(body["styled"] as? Bool, false)
    }

    func testBothInputsAndAMissingFileAreErrors() throws {
        let both = try respond([
            "jsonrpc": "2.0", "id": 5, "method": "tools/call",
            "params": ["name": "stats", "arguments": ["markdown": "# A", "path": "nope.md"]],
        ])
        let bothResult = try XCTUnwrap(both["result"] as? [String: Any])
        XCTAssertEqual(bothResult["isError"] as? Bool, true)

        let missing = try respond([
            "jsonrpc": "2.0", "id": 6, "method": "tools/call",
            "params": ["name": "stats", "arguments": ["path": "/tmp/hashmark-mcp-does-not-exist.md"]],
        ])
        let missingResult = try XCTUnwrap(missing["result"] as? [String: Any])
        XCTAssertEqual(missingResult["isError"] as? Bool, true)
    }

    func testUnknownMethodAndParseError() throws {
        let unknown = try respond(["jsonrpc": "2.0", "id": 7, "method": "resources/list"])
        let error = try XCTUnwrap(unknown["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? Int, -32601)

        let parsed = try XCTUnwrap(MCPServer.respond(to: "{"))
        let object = try JSONSerialization.jsonObject(with: Data(parsed.utf8)) as? [String: Any]
        let parseError = try XCTUnwrap(object?["error"] as? [String: Any])
        XCTAssertEqual(parseError["code"] as? Int, -32700)
    }

    func testInitializedNotificationHasNoResponse() {
        let data = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(MCPServer.respond(to: String(decoding: data ?? Data(), as: UTF8.self)))
        XCTAssertNil(MCPServer.respond(to: "   \n"))
    }

    func testPathIsReadOnly() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("hashmark-mcp-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("note.md")
        let source = "# From disk\n\nOne two.\n"
        try source.write(to: file, atomically: true, encoding: .utf8)
        let before = try Data(contentsOf: file)

        let response = try respond([
            "jsonrpc": "2.0", "id": 8, "method": "tools/call",
            "params": ["name": "outline", "arguments": ["path": file.path]],
        ])
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let body = try toolText(result)
        let headings = try XCTUnwrap(body["headings"] as? [[String: Any]])
        XCTAssertEqual(headings.first?["title"] as? String, "From disk")
        XCTAssertEqual(try Data(contentsOf: file), before, "reading a path must not change the file")
    }
}
