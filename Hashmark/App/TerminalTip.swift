import Foundation

/// The tip in an empty window's status bar: "Live in the terminal? Set up the hashmark command.",
/// linking to hashmarkmd.com/cli, or, in a build that carries the command (the direct download),
/// installing it. Quiet and Mac only. Once closed, or once the command is installed, it's gone.
enum TerminalTip {
    static let dismissedKey = "TerminalTipDismissed"
    static var url: URL { CLIInstaller.docsURL }

    static func isDismissed(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: dismissedKey)
    }

    static func dismiss(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: dismissedKey)
    }

    /// Shown in a window with no file and no text yet, until it has been closed once (or this
    /// copy's command is installed).
    static func shows(hasFile: Bool, isEmpty: Bool, defaults: UserDefaults = .standard,
                      installed: Bool = CLIInstaller.isInstalled) -> Bool {
        !hasFile && isEmpty && !installed && !isDismissed(in: defaults)
    }
}
