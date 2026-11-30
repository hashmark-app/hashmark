import Foundation
import HashmarkCore

/// One-time import of settings from the app's previous name ("Markdown Reader",
/// bundle id `com.toddw.MarkdownReader`): preferences such as Vim mode, remote
/// media, font size, view mode and window size, plus custom preview themes.
enum LegacyMigration {
    static let legacyDomain = "com.toddw." + "MarkdownReader"
    static let legacyAppFolder = "Markdown" + " Reader"
    static let doneKey = "MigratedFromMarkdownReader"

    static func run(defaults: UserDefaults = .standard,
                    legacySettings: [String: Any]? = UserDefaults.standard.persistentDomain(forName: legacyDomain),
                    applicationSupport: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                    themesFolder: URL = PreviewThemes.themesFolder) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defer { defaults.set(true, forKey: doneKey) }

        // Settings already chosen in the new app win.
        for (key, value) in legacySettings ?? [:] where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }

        let oldThemes = applicationSupport.appendingPathComponent(legacyAppFolder, isDirectory: true)
            .appendingPathComponent("Themes", isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: oldThemes.path), !fm.fileExists(atPath: themesFolder.path) {
            try? fm.createDirectory(at: themesFolder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.copyItem(at: oldThemes, to: themesFolder)
        }
    }
}
