import AppKit
import HashmarkCore

/// `hashmark`: open documents in Hashmark from the terminal, wait for them (EDITOR), open piped
/// input, or print a document rendered for the terminal. See `CLIInvocation` for the grammar.

enum ExitCode {
    static let ok: Int32 = 0
    static let failure: Int32 = 1
    static let usage: Int32 = 64       // EX_USAGE
    static let noInput: Int32 = 66     // EX_NOINPUT
    static let unavailable: Int32 = 69 // EX_UNAVAILABLE
}

func fail(_ message: String, _ code: Int32) -> Never {
    FileHandle.standardError.write(Data("hashmark: \(message)\n".utf8))
    exit(code)
}

let invocation: CLIInvocation
do {
    invocation = try CLIInvocation.parse(Array(CommandLine.arguments.dropFirst()),
                                         standardInputIsTerminal: isatty(STDIN_FILENO) != 0)
} catch {
    fail("\(error)\nRun 'hashmark --help' for usage.", ExitCode.usage)
}

switch invocation.command {
case .help:
    print(CLIHelp.text)
case .version:
    let version = AppLocator.appURL.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "unknown"
    print("hashmark \(version)")
case .cat(let request):
    exit(Cat.run(request))
case .open(let request):
    exit(Opener.run(request))
}

// MARK: cat

enum Cat {
    static func run(_ request: CatRequest) -> Int32 {
        let data: Data
        if let path = request.path {
            guard let contents = FileManager.default.contents(atPath: path) else { fail("can't read \(path)", ExitCode.noInput) }
            data = contents
        } else {
            data = FileHandle.standardInput.readDataToEndOfFile()
        }
        let text = (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
        let terminal = isatty(STDOUT_FILENO) != 0
        let styled: Bool
        switch request.color {
        case .always: styled = true
        case .never: styled = false
        case .auto: styled = terminal && ProcessInfo.processInfo.environment["NO_COLOR"].map(\.isEmpty) ?? true
        }
        let width = request.width ?? (terminal ? terminalWidth() : nil)
        FileHandle.standardOutput.write(Data(TerminalRenderer.render(text, options: .init(styled: styled, width: width, frontMatter: request.frontMatter)).utf8))
        return ExitCode.ok
    }

    static func terminalWidth() -> Int {
        var size = winsize()
        if ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 { return Int(size.ws_col) }
        return Int(ProcessInfo.processInfo.environment["COLUMNS"] ?? "") ?? 80
    }
}

// MARK: Finding the app

enum AppLocator {
    static let bundleIdentifier = "com.toddw.Hashmark"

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
        guard let appURL = AppLocator.appURL else { fail("can't find Hashmark.app", ExitCode.unavailable) }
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
                fail("can't keep the piped input: \(error.localizedDescription)", ExitCode.failure)
            }
        } else {
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            var paths: [String] = []
            for path in request.paths {
                let url = URL(fileURLWithPath: path, relativeTo: cwd).standardizedFileURL
                guard FileManager.default.fileExists(atPath: url.path) else { fail("no such file or folder: \(path)", ExitCode.noInput) }
                paths.append(url.path)
            }
            userInfo[CLIChannel.Key.action] = "open"
            userInfo[CLIChannel.Key.paths] = paths
        }
        // The running app; if several copies of it are running, the newest that answers.
        let copies = AppLocator.runningCopies(of: appURL)
        for (index, app) in copies.enumerated() {
            let last = index == copies.count - 1
            if let result = send(userInfo, to: app, wait: request.wait, timeout: last ? 20 : 4) { return result }
        }
        guard copies.isEmpty, let app = AppLocator.launch(appURL) else { fail("Hashmark didn't respond", ExitCode.unavailable) }
        guard let result = send(userInfo, to: app, wait: request.wait, timeout: 20) else { fail("Hashmark didn't respond", ExitCode.unavailable) }
        return result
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
        if let error { fail(error, ExitCode.failure) }
        if info[CLIChannel.Key.activate] as? Bool ?? true { app.activate() }
        guard wait else { return ExitCode.ok }
        signal(SIGINT, SIG_DFL)
        while !closed && !app.isTerminated { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
        return ExitCode.ok
    }
}
