import AppKit

/// Hashmark ▸ Install Command Line Tool… / Uninstall Command Line Tool…: a link at
/// /usr/local/bin/hashmark to the tool inside the app (so it updates with the app). Creating or
/// removing it needs an administrator password, asked for by macOS's standard prompt.
enum CLIInstaller {
    static let linkPath = "/usr/local/bin/hashmark"
    static var toolURL: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/hashmark") }

    /// Where /usr/local/bin/hashmark points, if it's a link.
    static var installedTarget: String? { try? FileManager.default.destinationOfSymbolicLink(atPath: linkPath) }
    static var isInstalled: Bool { installedTarget == toolURL.path }
    /// Whether /usr/local/bin/hashmark is a link to some copy of Hashmark's tool (safe to remove).
    static var linkIsHashmarks: Bool { installedTarget?.hasSuffix(".app/Contents/Helpers/hashmark") ?? false }

    static func install() {
        let alert = NSAlert()
        alert.messageText = L10n.text("Install the “hashmark” command?")
        alert.informativeText = L10n.format("This adds %@, a link to the command inside Hashmark, so you can type “hashmark file.md” in Terminal (and use “hashmark --wait” as your editor for git). macOS will ask for an administrator password to add it.", linkPath)
        alert.addButton(withTitle: L10n.text("Install"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let command = "mkdir -p /usr/local/bin && ln -sfn \(quoted(toolURL.path)) \(quoted(linkPath))"
        guard runAsAdministrator(command, prompt: L10n.text("Hashmark wants to add the “hashmark” command to /usr/local/bin.")) else { return }
        report(isInstalled ? L10n.text("The “hashmark” command is installed.") : L10n.text("The “hashmark” command couldn't be installed."),
               detail: isInstalled ? L10n.text("Try “hashmark --help” in Terminal. To remove it, choose Hashmark ▸ Uninstall Command Line Tool.") : "")
    }

    static func uninstall() {
        guard linkIsHashmarks else {
            report(L10n.text("Nothing to uninstall."), detail: FileManager.default.fileExists(atPath: linkPath)
                   ? L10n.format("%@ isn't Hashmark's, so it was left alone.", linkPath) : L10n.format("%@ doesn't exist.", linkPath))
            return
        }
        let alert = NSAlert()
        alert.messageText = L10n.text("Remove the “hashmark” command?")
        alert.informativeText = L10n.format("This removes %@. macOS will ask for an administrator password.", linkPath)
        alert.addButton(withTitle: L10n.text("Remove"))
        alert.addButton(withTitle: L10n.text("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard runAsAdministrator("rm -f \(quoted(linkPath))", prompt: L10n.text("Hashmark wants to remove the “hashmark” command from /usr/local/bin.")) else { return }
        report(FileManager.default.fileExists(atPath: linkPath) ? L10n.text("The “hashmark” command couldn't be removed.") : L10n.text("The “hashmark” command was removed."), detail: "")
    }

    /// Runs a shell command with administrator rights after macOS's password prompt; false if
    /// the user cancelled or it failed.
    private static func runAsAdministrator(_ command: String, prompt: String) -> Bool {
        let source = "do shell script \(appleScriptString(command)) with prompt \(appleScriptString(prompt)) with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 { // -128: cancelled
            report(L10n.text("Something went wrong."), detail: error[NSAppleScript.errorMessage] as? String ?? "")
        }
        return error == nil
    }

    static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func report(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}
