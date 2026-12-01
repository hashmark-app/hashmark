import Foundation

/// A Model Context Protocol server on standard input and output (`hashmark mcp`).
///
/// Read-only: the tools render, list headings, count, and check a document. They never write a
/// file, open a window, or make a network request. The protocol is JSON-RPC 2.0, newline
/// delimited, the subset MCP clients use: initialize, tools/list, tools/call.
///
/// Protocol version: 2024-11-05 (stdio, no notifications required of the client).
public enum MCPServer {
    public static let protocolVersion = "2024-11-05"
    public static let serverName = "hashmark"
    public static let serverVersion = "1.0"

    public struct Tool: Equatable {
        public var name: String
        public var description: String
        public var inputSchema: [String: Any]

        public init(name: String, description: String, inputSchema: [String: Any]) {
            self.name = name
            self.description = description
            self.inputSchema = inputSchema
        }

        public static func == (lhs: Tool, rhs: Tool) -> Bool { lhs.name == rhs.name }
    }

    /// Tools a client can call. Order is stable.
    public static let tools: [Tool] = [
        Tool(
            name: "render_markdown",
            description: "Render Markdown for the terminal, the same way `hashmark cat` does. Read-only. No network.",
            inputSchema: objectSchema(properties: [
                "markdown": stringProperty("Markdown source. Use this or path, not both."),
                "path": stringProperty("Path of a Markdown file to read. Use this or markdown, not both."),
                "styled": boolProperty("ANSI styling. Default false."),
                "width": integerProperty("Wrap at this many columns (at least 20). Omit for no wrapping."),
                "front_matter": boolProperty("Include YAML front matter. Default false."),
            ], required: [])
        ),
        Tool(
            name: "render_html",
            description: "Render Markdown to sanitized HTML (a fragment, or a standalone page). Read-only. No network, no scripts.",
            inputSchema: objectSchema(properties: [
                "markdown": stringProperty("Markdown source. Use this or path, not both."),
                "path": stringProperty("Path of a Markdown file to read. Use this or markdown, not both."),
                "front_matter": boolProperty("Include YAML front matter. Default false."),
                "page": boolProperty("Wrap the fragment in a standalone HTML page. Default false."),
                "title": stringProperty("Page title, used only with page=true."),
            ], required: [])
        ),
        Tool(
            name: "outline",
            description: "List the document's headings (level, title, 1-based line, anchor), the same outline the sidebar shows. Read-only.",
            inputSchema: objectSchema(properties: [
                "markdown": stringProperty("Markdown source. Use this or path, not both."),
                "path": stringProperty("Path of a Markdown file to read. Use this or markdown, not both."),
                "front_matter": boolProperty("Ignored. Headings come from the body."),
            ], required: [])
        ),
        Tool(
            name: "stats",
            description: "Word count, character count, and reading time (230 words a minute), the same counts as the status bar. Read-only.",
            inputSchema: objectSchema(properties: [
                "markdown": stringProperty("Markdown source. Use this or path, not both."),
                "path": stringProperty("Path of a Markdown file to read. Use this or markdown, not both."),
            ], required: [])
        ),
        Tool(
            name: "validate",
            description: "Check that a document can be read and rendered. Reports headings and counts. Read-only. Does not modify the file.",
            inputSchema: objectSchema(properties: [
                "markdown": stringProperty("Markdown source. Use this or path, not both."),
                "path": stringProperty("Path of a Markdown file to read. Use this or markdown, not both."),
            ], required: [])
        ),
    ]

    /// One JSON-RPC message in, zero or one messages out. A notification (no id) returns nil.
    /// A parse failure returns an error response only when the message had an id.
    public static func respond(to line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let data = trimmed.data(using: .utf8),
              let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encode(errorResponse(id: NSNull(), code: -32700, message: "parse error"))
        }
        let id = message["id"] ?? NSNull()
        let hasID = message["id"] != nil
        guard message["jsonrpc"] as? String == "2.0" else {
            return hasID ? encode(errorResponse(id: id, code: -32600, message: "invalid request")) : nil
        }
        guard let method = message["method"] as? String else {
            return hasID ? encode(errorResponse(id: id, code: -32600, message: "invalid request")) : nil
        }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return encode(resultResponse(id: id, result: initializeResult()))
        case "notifications/initialized", "initialized":
            return nil
        case "ping":
            return hasID ? encode(resultResponse(id: id, result: [String: Any]())) : nil
        case "tools/list":
            return encode(resultResponse(id: id, result: ["tools": tools.map(toolJSON)]))
        case "tools/call":
            return encode(resultResponse(id: id, result: call(params)))
        default:
            // Notifications we don't know are ignored. Requests get method-not-found.
            return hasID ? encode(errorResponse(id: id, code: -32601, message: "method not found: \(method)")) : nil
        }
    }

    /// Reads newline-delimited JSON-RPC from `input` and writes responses to `output`.
    /// Stops at end of input. Does not open sockets.
    public static func run(input: FileHandle = .standardInput, output: FileHandle = .standardOutput) {
        while let line = readLine(from: input) {
            guard let response = respond(to: line) else { continue }
            output.write(Data(response.utf8))
        }
    }

    // MARK: Tools

    static func call(_ params: [String: Any]) -> [String: Any] {
        guard let name = params["name"] as? String else {
            return toolError("tools/call needs a name")
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        switch name {
        case "render_markdown": return renderMarkdown(arguments)
        case "render_html": return renderHTML(arguments)
        case "outline": return outline(arguments)
        case "stats": return stats(arguments)
        case "validate": return validate(arguments)
        default: return toolError("unknown tool \(name)")
        }
    }

    private static func renderMarkdown(_ arguments: [String: Any]) -> [String: Any] {
        do {
            let loaded = try load(arguments)
            let styled = bool(arguments["styled"]) ?? false
            let width = integer(arguments["width"])
            if let width, width < 20 { return toolError("width must be at least 20") }
            let frontMatter = bool(arguments["front_matter"]) ?? false
            let text = CLIDocument.terminalText(loaded.text, styled: styled, width: width, frontMatter: frontMatter)
            return toolText(CLIJSON.string([
                "ok": true, "command": "cat", "text": text, "styled": styled, "width": width ?? NSNull(),
            ]))
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private static func renderHTML(_ arguments: [String: Any]) -> [String: Any] {
        do {
            let loaded = try load(arguments)
            let frontMatter = bool(arguments["front_matter"]) ?? false
            let page = bool(arguments["page"]) ?? false
            let title = arguments["title"] as? String ?? ""
            let html = page
                ? CLIDocument.htmlPage(of: loaded.text, frontMatter: frontMatter, title: title)
                : CLIDocument.htmlFragment(of: loaded.text, frontMatter: frontMatter)
            return toolText(CLIJSON.string([
                "ok": true, "command": "html", "html": html, "page": page,
            ]))
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private static func outline(_ arguments: [String: Any]) -> [String: Any] {
        do {
            let loaded = try load(arguments)
            let headings = CLIDocument.headings(of: loaded.text, frontMatter: false)
            return toolText(CLIJSON.string([
                "ok": true, "command": "headings", "headings": CLIJSON.headings(headings),
            ]))
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private static func stats(_ arguments: [String: Any]) -> [String: Any] {
        do {
            let loaded = try load(arguments)
            let stats = CLIDocument.statistics(of: loaded.text)
            return toolText(CLIJSON.string(CLIJSON.stats(words: stats.words, characters: stats.characters, readingMinutes: stats.readingMinutes)))
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private static func validate(_ arguments: [String: Any]) -> [String: Any] {
        do {
            let loaded = try load(arguments)
            let headings = CLIDocument.headings(of: loaded.text, frontMatter: false)
            let stats = CLIDocument.statistics(of: loaded.text)
            return toolText(CLIJSON.string([
                "ok": true,
                "command": "validate",
                "valid": true,
                "headings": headings.count,
                "words": stats.words,
                "characters": stats.characters,
            ]))
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    /// JSON numbers arrive as NSNumber. Bool is an NSNumber too, so a bool is not a width.
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }

    private static func bool(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// A document from `markdown` or from `path`. Both together is an error. A missing path
    /// is an error. The file is only read.
    static func load(_ arguments: [String: Any]) throws -> CLIDocument.Loaded {
        let markdown = arguments["markdown"] as? String
        let path = arguments["path"] as? String
        switch (markdown, path) {
        case (nil, nil):
            throw MCPInputError("provide markdown or path")
        case (.some, .some):
            throw MCPInputError("provide markdown or path, not both")
        case let (.some(text), nil):
            return CLIDocument.Loaded(text: text, path: nil)
        case let (nil, .some(path)):
            let url = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)).standardizedFileURL
            guard let data = FileManager.default.contents(atPath: url.path) else {
                throw MCPInputError("can't read \(path)")
            }
            let text = (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
            return CLIDocument.Loaded(text: text, path: url.path)
        }
    }

    // MARK: JSON-RPC

    static func initializeResult() -> [String: Any] {
        [
            "protocolVersion": protocolVersion,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": serverName, "version": serverVersion],
            "instructions": "Read-only Hashmark tools. They render Markdown, list headings, and count words. They do not write files or use the network.",
        ]
    }

    private static func toolJSON(_ tool: Tool) -> [String: Any] {
        ["name": tool.name, "description": tool.description, "inputSchema": tool.inputSchema]
    }

    private static func toolText(_ text: String) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": false]
    }

    private static func toolError(_ message: String) -> [String: Any] {
        ["content": [["type": "text", "text": message]], "isError": true]
    }

    private static func resultResponse(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func encode(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    private static func objectSchema(properties: [String: Any], required: [String]) -> [String: Any] {
        [
            "type": "object",
            "properties": properties,
            "required": required,
            "additionalProperties": false,
        ]
    }

    private static func stringProperty(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    private static func boolProperty(_ description: String) -> [String: Any] {
        ["type": "boolean", "description": description]
    }

    private static func integerProperty(_ description: String) -> [String: Any] {
        ["type": "integer", "description": description]
    }

    /// One line, without the newline. nil at end of input.
    private static func readLine(from handle: FileHandle) -> String? {
        var bytes = Data()
        while true {
            let next = handle.readData(ofLength: 1)
            if next.isEmpty {
                return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
            }
            if next == Data("\n".utf8) { break }
            bytes.append(next)
        }
        if bytes.last == 0x0D { bytes.removeLast() }
        return String(decoding: bytes, as: UTF8.self)
    }
}

struct MCPInputError: Error, LocalizedError, Equatable {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
