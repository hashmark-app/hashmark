import Foundation

/// How the `hashmark` command talks to the running app: distributed notifications addressed to
/// one app process (no Apple Events, so no "control Hashmark" permission prompt; no URL scheme,
/// so web pages can't trigger it). The tool posts a request with a token; the app answers with
/// an acknowledgement and, for `--wait`, again when the documents' windows have closed.
public enum CLIChannel {
    public static func requestName(processIdentifier pid: Int32) -> Notification.Name {
        Notification.Name("com.toddw.Hashmark.cli.request.\(pid)")
    }
    public static func acknowledgementName(token: String) -> Notification.Name {
        Notification.Name("com.toddw.Hashmark.cli.ack.\(token)")
    }
    public static func closedName(token: String) -> Notification.Name {
        Notification.Name("com.toddw.Hashmark.cli.closed.\(token)")
    }

    /// Set in the environment of an app the tool launched only to do a job (an export): the app
    /// then opens no untitled window at launch, and is not brought forward.
    public static let backgroundLaunchVariable = "HASHMARK_CLI_BACKGROUND"

    /// Set in the environment of an app the tool launched for a request (open, pipe, or export).
    /// A request always follows, so AppKit should not also open an untitled document at launch.
    public static let cliLaunchVariable = "HASHMARK_CLI_LAUNCH"

    /// Whether a new process with this environment should open an untitled document at launch.
    public static func shouldOpenUntitledFile(environment: [String: String]) -> Bool {
        if environment[backgroundLaunchVariable] != nil { return false }
        if environment[cliLaunchVariable] != nil { return false }
        return environment["MDR_OPEN_FILE"] == nil && environment["HASHMARK_SELFTEST"] == nil
    }

    public enum Key {
        public static let token = "token"
        /// "open" (paths), "untitled" (file: piped input, written to the spool directory) or
        /// "export-pdf" (file: the Markdown; output: where the PDF goes; title).
        public static let action = "action"
        public static let output = "output"
        /// Export only: replace a file already at `output` (otherwise that's an error).
        public static let overwrite = "overwrite"
        public static let title = "title"
        public static let paths = "paths"
        public static let file = "file"
        public static let wait = "wait"
        /// Bring the app to the front (default true; the tests turn it off).
        public static let activate = "activate"
        /// In an acknowledgement: what went wrong, if anything.
        public static let error = "error"
    }

    /// Where the tool leaves piped input for the app to open as an untitled document (the
    /// user's own temporary folder; the app reads only files in here, then deletes them).
    public static var spoolDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("com.toddw.Hashmark.cli", isDirectory: true)
    }

    /// Whether `url` is a file the tool spooled (inside the spool directory, not a link out of it).
    public static func isSpooledFile(_ url: URL) -> Bool {
        let file = url.resolvingSymlinksInPath().standardizedFileURL
        let spool = spoolDirectory.resolvingSymlinksInPath().standardizedFileURL
        return file.deletingLastPathComponent().path == spool.path && file.pathExtension == "md"
    }
}
