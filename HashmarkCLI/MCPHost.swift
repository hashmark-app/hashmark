import AppKit
import HashmarkCore

/// `hashmark mcp`: the MCP server, with what it needs from outside HashmarkCore. Mermaid
/// diagrams are parsed here, in a hidden web view (as the app does; no window, no Dock icon).
/// PDF export and opening go to the Hashmark app (`AppChannel`), launched in the background
/// for an export.
enum MCPHost {
    static func serve() -> Never {
        // A process that can host a web view, but never appears: no Dock icon, no menu bar.
        NSApplication.shared.setActivationPolicy(.prohibited)
        if let app = AppLocator.appURL.flatMap(Bundle.init(url:)) { MermaidRenderer.scriptBundle = app }
        let host = MCPServer.Host(checkDiagrams: checkDiagrams, exportPDF: exportPDF, open: open)
        Task {
            await MCPServer.run(host: host)
            exit(ExitCode.ok)
        }
        RunLoop.main.run()
        exit(ExitCode.ok)
    }

    @MainActor
    static func checkDiagrams(_ sources: [String]) async -> [String: String] {
        await withCheckedContinuation { continuation in
            MermaidRenderer.shared.render(sources) {
                var errors: [String: String] = [:]
                for source in sources {
                    if case .failed(let message)? = DiagramCache.shared.entry(for: source) { errors[source] = message }
                }
                continuation.resume(returning: errors)
            }
        }
    }

    @MainActor
    static func exportPDF(_ input: MCPServer.DocumentInput, to output: URL, title: String?, overwrite: Bool) async throws {
        let file: URL
        switch input {
        case .file(let url): file = url
        case .text(let text): file = try Opener.spool(Data(text.utf8)) // the app reads it once, then deletes it
        }
        var info: [String: Any] = [
            CLIChannel.Key.action: "export-pdf",
            CLIChannel.Key.file: file.path,
            CLIChannel.Key.output: output.path,
            CLIChannel.Key.overwrite: overwrite,
        ]
        if let title { info[CLIChannel.Key.title] = title }
        // The app answers when the PDF is written: a long document takes a while.
        try await AppChannel.request(info, wait: false, background: true, timeout: 600)
    }

    @MainActor
    static func open(_ url: URL) async throws {
        try await AppChannel.request([CLIChannel.Key.action: "open", CLIChannel.Key.paths: [url.path]], wait: false)
    }
}

/// The app's open-timing trace, which the shared Mermaid renderer marks; not used here.
enum OpenTrace {
    static func mark(_ label: String) {}
}
