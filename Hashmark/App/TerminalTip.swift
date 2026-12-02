import Foundation

/// The tip in an empty window's status bar: "Live in the terminal? Set up the hashmark command.",
/// linking to hashmarkmd.com/cli. Quiet and Mac only. Once closed, it never shows again.
enum TerminalTip {
    static let dismissedKey = "TerminalTipDismissed"
    static var url: URL { CLIInstaller.docsURL }

    static func isDismissed(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: dismissedKey)
    }

    static func dismiss(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: dismissedKey)
    }

    /// Shown in a window with no file and no text yet, until it has been closed once.
    static func shows(hasFile: Bool, isEmpty: Bool, defaults: UserDefaults = .standard) -> Bool {
        !hasFile && isEmpty && !isDismissed(in: defaults)
    }
}
