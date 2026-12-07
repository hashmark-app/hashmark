import AppKit
import HashmarkCore

/// `hashmark`: open documents in Hashmark from the terminal, wait for them (EDITOR), open piped
/// input, print a document, or serve Hashmark's tools over MCP. See `CLIInvocation` for the grammar.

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
        FileHandle.standardError.write(CLIJSON.data(CLIJSON.error(code: jsonCode, message: message)))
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
    MCPHost.serve() // never returns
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
        // JSON is read by programs: styling and wrapping only when asked for.
        let terminal = !jsonOutput && isatty(STDOUT_FILENO) != 0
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

    /// The app launched (or brought forward, if it's already running). `background`: not brought
    /// forward (it's been started to do a job, such as an export). A request always follows, so
    /// the app is told not to open an untitled document at launch.
    static func launch(_ url: URL, background: Bool = false) async -> NSRunningApplication? {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !background
        var environment = [CLIChannel.cliLaunchVariable: "1"]
        if background { environment[CLIChannel.backgroundLaunchVariable] = "1" }
        configuration.environment = environment
        return try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

// MARK: Opening

enum Opener {
    static func run(_ request: OpenRequest) -> Int32 {
        var userInfo: [String: Any] = [CLIChannel.Key.wait: request.wait]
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
        do {
            try AppChannel.deliver(userInfo, wait: request.wait)
        } catch AppChannel.Failure.unavailable(let message) {
            fail(message, ExitCode.unavailable, jsonCode: "unavailable")
        } catch AppChannel.Failure.failed(let message) {
            fail(message, ExitCode.failure, jsonCode: "open_failed")
        } catch {
            fail(error.localizedDescription, ExitCode.failure, jsonCode: "open_failed")
        }
        return finishOpen(request, ExitCode.ok)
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

}

/// Requests to the running app (launched if needed) over `CLIChannel`. Throws instead of exiting,
/// so the MCP server can report a failure and carry on.
enum AppChannel {
    enum Failure: Error {
        /// No app, or it didn't answer.
        case unavailable(String)
        /// The app answered with an error.
        case failed(String)
    }

    /// Delivers `info` and returns once the app has acknowledged it (and, with `wait`, once the
    /// documents' windows have closed). For the one-shot commands: it turns the run loop until
    /// the asynchronous delivery is done.
    static func deliver(_ info: [String: Any], wait: Bool, background: Bool = false, timeout: TimeInterval = 20) throws {
        var result: Result<Void, Error>?
        Task { @MainActor in
            do {
                try await request(info, wait: wait, background: background, timeout: timeout)
                result = .success(())
            } catch {
                result = .failure(error)
            }
        }
        while result == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        try result?.get()
    }

    /// The same, for code already running on the main actor (the MCP server): it waits by
    /// suspending, so the main thread stays free to receive the app's answer.
    /// `background`: launch without activating or opening an untitled window (exports).
    /// `timeout`: how long the app may take to acknowledge.
    @MainActor
    static func request(_ info: [String: Any], wait: Bool, background: Bool = false, timeout: TimeInterval = 20) async throws {
        guard let appURL = AppLocator.appURL else { throw Failure.unavailable("can't find Hashmark.app") }
        // HASHMARK_CLI_NO_ACTIVATE=1 leaves the app where it is (the tests use it: making the test
        // host frontmost changes how AppKit behaves in later tests).
        let activate = !background && ProcessInfo.processInfo.environment["HASHMARK_CLI_NO_ACTIVATE"] != "1"
        var userInfo = info
        userInfo[CLIChannel.Key.activate] = activate
        let copies = AppLocator.runningCopies(of: appURL)
        for (index, app) in copies.enumerated() {
            let last = index == copies.count - 1
            if try await send(userInfo, to: app, wait: wait, timeout: last ? max(timeout, 20) : 4) { return }
        }
        guard copies.isEmpty, let app = await AppLocator.launch(appURL, background: background) else {
            throw Failure.unavailable("Hashmark didn't respond")
        }
        guard try await send(userInfo, to: app, wait: wait, timeout: max(timeout, 20)) else { throw Failure.unavailable("Hashmark didn't respond") }
    }

    /// Answers to one request, filled in by the notification observers. Only touched on the main
    /// thread (distributed notifications arrive on its run loop), hence unchecked.
    private final class Answer: @unchecked Sendable {
        var acknowledged = false, closed = false
        var error: String?
    }

    /// Sends the request to one app process; false if it didn't answer within `timeout`.
    @MainActor
    private static func send(_ info: [String: Any], to app: NSRunningApplication, wait: Bool, timeout: TimeInterval) async throws -> Bool {
        let token = UUID().uuidString
        var userInfo = info
        userInfo[CLIChannel.Key.token] = token
        let center = DistributedNotificationCenter.default()
        let answer = Answer()
        // No queue: the observers run on the main thread as the notifications arrive, whether or
        // not the main queue is busy.
        let ackObserver = center.addObserver(forName: CLIChannel.acknowledgementName(token: token), object: nil, queue: nil) { note in
            answer.error = note.userInfo?[CLIChannel.Key.error] as? String
            answer.acknowledged = true
        }
        let closedObserver = center.addObserver(forName: CLIChannel.closedName(token: token), object: nil, queue: nil) { _ in answer.closed = true }
        defer {
            center.removeObserver(ackObserver)
            center.removeObserver(closedObserver)
        }
        // The request is posted until it's acknowledged (the app may still be starting; it acts on
        // each token once).
        let name = CLIChannel.requestName(processIdentifier: app.processIdentifier)
        let deadline = Date().addingTimeInterval(timeout)
        while !answer.acknowledged {
            guard Date() < deadline, !app.isTerminated else { return false }
            center.postNotificationName(name, object: nil, userInfo: userInfo, deliverImmediately: true)
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if let error = answer.error { throw Failure.failed(error) }
        if info[CLIChannel.Key.activate] as? Bool ?? true { app.activate() }
        guard wait else { return true }
        signal(SIGINT, SIG_DFL)
        while !answer.closed && !app.isTerminated { try? await Task.sleep(nanoseconds: 250_000_000) }
        return true
    }
}
