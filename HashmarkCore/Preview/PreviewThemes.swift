import Foundation

/// A stylesheet layered on top of the base preview CSS.
public struct PreviewTheme: Equatable {
    public let id: String
    public let name: String
    public let css: String
}

/// Built-in preview themes plus user themes (`.css` files in the Themes folder).
public enum PreviewThemes {
    public static let defaultID = "github"

    /// The theme name, doubled when a UI test asks for the pseudo-locale. HashmarkCore cannot see
    /// the app's `L10n`, so the same rule lives here.
    static func localizedName(_ key: String.LocalizationValue) -> String {
        // The catalog lives in the app bundle. A framework lookup would miss it.
        let value = String(localized: key, bundle: .main)
        guard ProcessInfo.processInfo.environment["HASHMARK_PSEUDO_LOCALE"] == "1", !value.isEmpty else { return value }
        return "⟦\(value)\(value)⟧"
    }

    public static let builtIn: [PreviewTheme] = [
        PreviewTheme(id: "github", name: Self.localizedName("GitHub"), css: ""),
        PreviewTheme(id: "academic", name: Self.localizedName("Academic"), css: """
        body { font: 18px/1.7 "Iowan Old Style", "Charter", "Palatino", Georgia, serif; }
        .markdown-body { max-width: 720px; padding-top: 48px; }
        .markdown-body p, .markdown-body li { text-align: justify; hyphens: auto; -webkit-hyphens: auto; }
        h1, h2, h3, h4, h5, h6 { font-family: inherit; font-weight: 600; }
        h1 { text-align: center; border-bottom: 0; font-size: 2.1em; margin-bottom: 1em; }
        h2 { border-bottom: 0; font-variant: small-caps; letter-spacing: .02em; }
        blockquote { font-style: italic; border-left-width: 2px; }
        table { font-size: .9em; }
        """),
        PreviewTheme(id: "typewriter", name: Self.localizedName("Typewriter"), css: """
        :root { --fg: #2b2b2b; --bg: #fbfaf7; --bg-subtle: #f1efe9; --link: #1f6fb2; }
        @media (prefers-color-scheme: dark) { :root { --fg: #d6d3cc; --bg: #1c1b19; --bg-subtle: #262522; --link: #7fb2e5; } }
        body { font: 16px/1.75 ui-monospace, "SF Mono", Menlo, monospace; }
        .markdown-body { max-width: 760px; padding-top: 48px; }
        h1, h2, h3, h4, h5, h6 { font-weight: 700; }
        h1, h2 { border-bottom: 0; }
        h1::before { content: "# "; color: var(--fg-muted); }
        h2::before { content: "## "; color: var(--fg-muted); }
        code, pre { font-size: 92%; }
        """),
        PreviewTheme(id: "solarized", name: Self.localizedName("Solarized"), css: """
        :root { --fg: #586e75; --fg-muted: #93a1a1; --bg: #fdf6e3; --bg-subtle: #eee8d5; --border: #e3dcc6;
                --border-muted: #e3dcc6; --link: #268bd2; --code-bg: #eee8d5; --accent: #2aa198; }
        @media (prefers-color-scheme: dark) {
          :root { --fg: #93a1a1; --fg-muted: #657b83; --bg: #002b36; --bg-subtle: #073642; --border: #0a4b5a;
                  --border-muted: #0a4b5a; --link: #268bd2; --code-bg: #073642; --accent: #2aa198; }
        }
        h1, h2, h3 { color: #cb4b16; }
        @media (prefers-color-scheme: dark) { h1, h2, h3 { color: #b58900; } }
        """),
    ]

    /// `~/Library/Application Support/<App>/Themes`
    public static var themesFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hashmark"
        return base.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("Themes", isDirectory: true)
    }

    public static let maxCustomThemeBytes = 512 * 1024

    public static func customThemes() -> [PreviewTheme] {
        let files = (try? FileManager.default.contentsOfDirectory(at: themesFolder, includingPropertiesForKeys: [.fileSizeKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "css" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { url in
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxCustomThemeBytes,
                      let css = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return PreviewTheme(id: "custom:" + url.lastPathComponent, name: url.deletingPathExtension().lastPathComponent,
                                    css: css)
            }
    }

    public static func theme(id: String) -> PreviewTheme {
        if let theme = builtIn.first(where: { $0.id == id }) { return theme }
        if id.hasPrefix("custom:"), let theme = customThemes().first(where: { $0.id == id }) { return theme }
        return builtIn[0]
    }

    /// Makes CSS safe to place inside a `<style>` element: it can never close the element.
    public static func embeddable(_ css: String) -> String {
        css.replacingOccurrences(of: "<", with: "\\3c ")
    }

    /// Creates the folder with an example theme the first time it's opened.
    public static func prepareThemesFolder() -> URL {
        let folder = themesFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let example = folder.appendingPathComponent("Example.css.txt")
        if !FileManager.default.fileExists(atPath: example.path) {
            let text = """
            /* Copy this file to "My Theme.css" (any name ending in .css) and it appears in
               View ▸ Preview Theme. It is applied on top of the default GitHub style. */
            :root { --fg: #222; --bg: #fffef8; --link: #b5179e; }
            @media (prefers-color-scheme: dark) { :root { --fg: #eee; --bg: #181818; } }
            body { font-family: "Avenir Next", sans-serif; }
            h1, h2 { border-bottom: 0; }
            """
            try? text.write(to: example, atomically: true, encoding: .utf8)
        }
        return folder
    }
}
