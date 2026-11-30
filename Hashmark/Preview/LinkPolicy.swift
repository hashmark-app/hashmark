import Foundation
import HashmarkCore

/// Decides what happens when the user activates a link in the preview.
/// The preview itself never navigates anywhere.
enum LinkAction: Equatable {
    /// Open in the user's default browser / mail client.
    case openExternally(URL)
    /// Open another markdown document in this app.
    case openDocument(URL)
    /// Reveal a local non-markdown file in Finder (never executed or opened).
    case revealInFinder(URL)
    case ignore
}

enum LinkPolicy {
    static let externalSchemes: Set<String> = ["http", "https", "mailto"]
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "txt"]

    static func action(for url: URL, fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> LinkAction {
        guard let scheme = url.scheme?.lowercased() else { return .ignore }
        if externalSchemes.contains(scheme) {
            if scheme != "mailto" && (url.host ?? "").isEmpty { return .ignore }
            return .openExternally(url)
        }
        let fileURL: URL
        if scheme == PreviewTemplate.scheme {
            guard url.host?.lowercased() == PreviewTemplate.host, url.path.hasPrefix("/") else { return .ignore }
            fileURL = URL(fileURLWithPath: url.path).standardizedFileURL
        } else if scheme == "file" {
            fileURL = url.standardizedFileURL
        } else {
            return .ignore
        }
        guard fileExists(fileURL) else { return .ignore }
        if markdownExtensions.contains(fileURL.pathExtension.lowercased()) {
            return .openDocument(fileURL)
        }
        return .revealInFinder(fileURL)
    }
}
