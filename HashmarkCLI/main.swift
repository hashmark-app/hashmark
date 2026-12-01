import AppKit
import HashmarkCore

/// `hashmark`: open documents in Hashmark from the terminal, wait for them (EDITOR), open piped
/// input, print a document, or serve read-only tools over MCP. See `CLIInvocation` for the grammar.

enum ExitCode {
    static let ok: Int32 = 0
    static let failure: Int32 = 1
    static let usage: Int32 = 64       // EX_USAGE
    static let noInput: Int32 = 66     // EX_NOINPUT
    static let unavailable: Int32 = 69 // EX_UNAVAILABLE
}

/// Human text on standard error, or one JSON object when `--json` was set. Always exits.
func fail(_ message: String, _ code: Int32, jsonCode: String = "error") -> Never {
    if jsonOutput {
        let payload = CLIJSON.error(code: jsonCode, message: message)
        // standardError can be the same descriptor as standard output (a terminal). Writing the
        // JSON there would land on standard output. Duplicate it so the error stays on stderr.
        let err = FileHandle(fileDescriptor: dup(STDERR_FILENO), closeOnDealloc: true)
        err.write(CLIJSON.data(payload))
    } else {
        FileHandle.standardError.write(Data("hashmark: \(message)\n".utf8))
    }
    exit(code)
}

func fail(_ error: CLIError) -> Never {
    fail(String(describing: error), ExitCode.usage, jsonCode: error.code)
}

var jsonOutput = false

let invocation: CLIInvocation
do {
    invocation = try CLIInvocation.parse(Array(CommandLine.arguments.dropFirst()),
                                         standardInputIsTerminal: isatty(STDIN_FILENO) != 0)
} catch let error as CLIError {
    // `--json` before a bad option still asks for a JSON error.
    jsonOutput = CommandLine.arguments.dropFirst().first == "--json"
    fail(error)
} catch {
    jsonOutput = CommandLine.arguments.dropFirst().first == "--json"
    fail("\(error)", ExitCode.usage, jsonCode: "usage")
}

jsonOutput = invocation.json

switch invocation.command {
case .help:
    emit(json: ["ok": true, "command": "help", "text": CLIHelp.text], plain: CLIHelp.text + "\n")
case .version:
    let version = AppLocator.version
    emit(json: ["ok": true, "command": "version", "version": version], plain: "hashmark \(version)\n")
case .cat(let request):
    exit(Cat.run(request))
case .headings(let request):
    exit(DocumentCommand.headings(request))
case .stats(let request):
    exit(DocumentCommand.stats(request))
case .html(let request):
    exit(DocumentCommand.html(request))
case .mcp:
    MCPServer.run()
    exit(ExitCode.ok)
case .open(let request):
    exit(Opener.run(request))
}

/// One JSON object, or the human text. JSON always ends with a newline.
func emit(json: [String: Any], plain: String) {
    if jsonOutput {
        FileHandle.standardOutput.write(CLIJSON.data(json))
    } else {
        FileHandle.standardOutput.write(Data(plain.utf8))
    }
}

// MARK: cat

enum Cat {
    static func run(_ request: CatRequest) -> Int32 {
        let text = readDocument(path: request.path)
        let terminal = isatty(STDOUT_FILENO) != 0
        let styled: Bool
        switch request.color {
        case .always: styled = true
        case .never: styled = false
        case .auto: styled = terminal && ProcessInfo.processInfo.environment["NO_COLOR"].map(\.isEmpty) ?? true
        }
        let width = request.width ?? (terminal ? terminalWidth() : nil)
        let rendered = CLIDocument.terminalText(text, styled: styled, width: width, frontMatter: request.frontMatter)
        emit(
            json: ["ok": true, "command": "cat", "text": rendered, "styled": styled, "width": width ?? NSNull()],
            plain: rendered
        )
        return ExitCode.ok
    }

    static func terminalWidth() -> Int {
        var size = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 { return Int(size.ws_col) }
        return Int(ProcessInfo.processInfo.environment["COLUMNS"] ?? "") ?? 80
    }
}

// MARK: Read-only document commands

enum DocumentCommand {
    static func headings(_ request: DocumentRequest) -> Int32 {
        let text = readDocument(path: request.path)
        let headings = CLIDocument.headings(of: text, frontMatter: request.frontMatter)
        if jsonOutput {
            emit(json: ["ok": true, "command": "headings", "headings": CLIJSON.headings(headings)], plain: "")
            return ExitCode.ok
        }
        let lines = headings.map { heading in
            let indent = String(repeating: "  ", count: max(0, heading.level - 1))
            let mark = String(repeating: "#", count: heading.level)
            return "\(heading.line)\t\(indent)\(mark) \(heading.title)"
        }
        emit(json: [:], plain: lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n"))
        return ExitCode.ok
    }

    static func stats(_ request: DocumentRequest) -> Int32 {
        let text = readDocument(path: request.path)
        let stats = CLIDocument.statistics(of: text)
        let plain = "\(stats.words) words, \(stats.characters) characters, \(stats.readingMinutes) min read\n"
        emit(json: CLIJSON.stats(words: stats.words, characters: stats.characters, readingMinutes: stats.readingMinutes), plain: plain)
        return ExitCode.ok
    }

    static func html(_ request: HTMLRequest) -> Int32 {
        let text = readDocument(path: request.document.path)
        let html = request.page
            ? CLIDocument.htmlPage(of: text, frontMatter: request.document.frontMatter, title: pageTitle(request.document.path))
            : CLIDocument.htmlFragment(of: text, frontMatter: request.document.frontMatter)
        emit(
            json: ["ok": true, "command": "html", "html": html, "page": request.page],
            plain: html.hasSuffix("\n") ? html : html + "\n"
        )
        return ExitCode.ok
    }

    static func pageTitle(_ path: String?) -> String {
        guard let path else { return "" }
        return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }
}

/// A file, or all of standard input. Missing files exit 66.
func readDocument(path: String?) -> String {
    let data: Data
    if let path {
        guard let contents = FileManager.default.contents(atPath: path) else {
            fail("can't read \(path)", ExitCode.noInput, jsonCode: "no_input")
        }
        data = contents
    } else {
        data = FileHandle.standardInput.readDataToEndOfFile()
    }
    return (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
}

// MARK: Finding the app

enum AppLocator {
    static let bundleIdentifier = "com.toddw.Hashmark"

    static var version: String {
        appURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "unknown"
    }

    /// The app this tool belongs to (it lives in Hashmark.app/Contents/Helpers, usually reached
    /// through a link in /usr/local/bin), or else the installed Hashmark.
    static var appURL: URL? {
        if let override = ProcessInfo.processInfo.environment["HASHMARK_APP"] { return URL(fileURLWithPath: override) }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let candidate = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if candidate.pathExtension == "app" { return candidate }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    /// Running copies of that app, most recently launched first (normally just one).
    static func runningCopies(of url: URL) -> [NSRunningApplication] {
        let wanted = url.resolvingSymlinksInPath().standardizedFileURL
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == wanted }
            .sorted { ($0.launchDate ?? .distantPast) > ($1.launchDate ?? .distantPast) }
    }

    /// The app launched (or brought forward, if it's already running).
    static func launch(_ url: URL) -> NSRunningApplication? {
        var launched: NSRunningApplication?
        var done = false
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, _ in
            launched = app
            done = true
        }
        let deadline = Date().addingTimeInterval(15)
        while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return launched
    }
}

// MARK: Opening

enum Opener {
    static func run(_ request: OpenRequest) -> Int32 {
        guard let appURL = AppLocator.appURL else { fail("can't find Hashmark.app", ExitCode.unavailable, jsonCode: "unavailable") }
        // HASHMARK_CLI_NO_ACTIVATE=1 leaves the app where it is (the tests use it: making the test
        // host frontmost changes how AppKit behaves in later tests).
        let activate = ProcessInfo.processInfo.environment["HASHMARK_CLI_NO_ACTIVATE"] != "1"
        var userInfo: [String: Any] = [CLIChannel.Key.wait: request.wait, CLIChannel.Key.activate: activate]
        if request.readStandardInput {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            do {
                userInfo[CLIChannel.Key.action] = "untitled"
                userInfo[CLIChannel.Key.file] = try spool(data).path
            } catch {
                fail("can't keep the piped input: \(error.localizedDescription)", ExitCode.failure, jsonCode: "spool_failed")
            }
        } else {
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            var paths: [String] = []
            for path in request.paths {
                let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
                guard FileManager.default.fileExists(atPath: url.path) else {
                    fail("no such file or folder: \(path)", ExitCode.noInput, jsonCode: "no_input")
                }
                paths.append(url.path)
            }
            userInfo[CLIChannel.Key.action] = "open"
            userInfo[CLIChannel.Key.paths] = paths
        }
        // The running app; if several copies of it are running, the newest that answers.
        let copies = AppLocator.runningCopies(of: appURL)
        for (index, app) in copies.enumerated() {
            let last = index == copies.count - 1
            if let result = send(userInfo, to: app, wait: request.wait, timeout: last ? 20 : 4) { return finishOpen(request, result) }
        }
        guard copies.isEmpty, let app = AppLocator.launch(appURL) else {
            fail("Hashmark didn't respond", ExitCode.unavailable, jsonCode: "unavailable")
        }
        guard let result = send(userInfo, to: app, wait: request.wait, timeout: 20) else {
            fail("Hashmark didn't respond", ExitCode.unavailable, jsonCode: "unavailable")
        }
        return finishOpen(request, result)
    }

    /// After a successful open, `--json` reports what was asked for. The human output stays empty.
    static func finishOpen(_ request: OpenRequest, _ code: Int32) -> Int32 {
        guard jsonOutput, code == ExitCode.ok else { return code }
        let payload: [String: Any] = [
            "ok": true,
            "command": "open",
            "paths": request.paths,
            "stdin": request.readStandardInput,
            "wait": request.wait,
        ]
        FileHandle.standardOutput.write(CLIJSON.data(payload))
        return code
    }

    /// Writes piped input where the app picks it up (private to the user, deleted once read).
    static func spool(_ data: Data) throws -> URL {
        let directory = CLIChannel.spoolDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent(UUID().uuidString + ".md")
        guard FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return file
    }

    /// Sends the request to one app process; nil if it didn't answer within `timeout`.
    static func send(_ info: [String: Any], to app: NSRunningApplication, wait: Bool, timeout: TimeInterval) -> Int32? {
        let token = UUID().uuidString
        var userInfo = info
        userInfo[CLIChannel.Key.token] = token
        let center = DistributedNotificationCenter.default()
        var acknowledged = false, closed = false
        var error: String?
        let ackObserver = center.addObserver(forName: CLIChannel.acknowledgementName(token: token), object: nil, queue: .main) { note in
            acknowledged = true
            error = note.userInfo?[CLIChannel.Key.error] as? String
        }
        let closedObserver = center.addObserver(forName: CLIChannel.closedName(token: token), object: nil, queue: .main) { _ in closed = true }
        defer {
            center.removeObserver(ackObserver)
            center.removeObserver(closedObserver)
        }
        // The request is posted until it's acknowledged (the app may still be starting).
        let name = CLIChannel.requestName(processIdentifier: app.processIdentifier)
        let deadline = Date().addingTimeInterval(timeout)
        while !acknowledged {
            guard Date() < deadline, !app.isTerminated else { return nil }
            center.postNotificationName(name, object: nil, userInfo: userInfo, deliverImmediately: true)
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        if let error { fail(error, ExitCode.failure, jsonCode: "open_failed") }
        if info[CLIChannel.Key.activate] as? Bool ?? true { app.activate() }
        guard wait else { return ExitCode.ok }
        signal(SIGINT, SIG_DFL)
        while !closed && !app.isTerminated { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
        return ExitCode.ok
    }
}
