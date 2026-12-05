import Foundation

/// The files beside a document opened from Files.
///
/// Opening a note grants that file only, not its folder, so the images and videos beside it
/// (`![Surf clip](surf-clip.mp4)`) can't be read. The reader then asks for the folder with the
/// folder picker; the grant is kept as a bookmark and used again for any document in that folder
/// or below it. (The Mac app's SandboxAccess does the same with an Open panel.)
enum FolderAccess {
    static let bookmarksKey = "FolderBookmarks"
    /// Folders being read in this process, by path. Access lasts as long as the process.
    private static var open: [String: URL] = [:]

    /// Whether the reader can read the files in `folder`, using a kept grant if there is one.
    static func canRead(_ folder: URL) -> Bool {
        #if DEBUG
        if let readable = readableForTesting { return readable(folder) }
        #endif
        begin(folder)
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
    }

    /// Starts using the kept grant for `url` or a folder that contains it. True when there was one.
    @discardableResult
    static func begin(_ url: URL) -> Bool {
        var candidate = path(of: url)
        while true {
            if open[candidate] != nil { return true }
            if let resolved = resolve(candidate), resolved.startAccessingSecurityScopedResource() {
                open[candidate] = resolved
                return true
            }
            let parent = (candidate as NSString).deletingLastPathComponent
            if parent == candidate || parent.isEmpty { return false }
            candidate = parent
        }
    }

    /// Keeps the grant for a folder chosen in the folder picker, and starts using it.
    static func remember(_ chosen: URL) {
        let key = path(of: chosen)
        if chosen.startAccessingSecurityScopedResource() { open[key] = chosen }
        guard let bookmark = try? chosen.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        var stored = UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        stored[key] = bookmark
        UserDefaults.standard.set(stored, forKey: bookmarksKey)
    }

    /// Whether `markdown` points at files beside it: a relative image, video or link target.
    static func referencesLocalFiles(_ markdown: String) -> Bool {
        markdown.range(of: #"\]\(\s*<?(?![a-zA-Z][a-zA-Z0-9+.-]*:|#|/)[^)\s]"#, options: .regularExpression) != nil
            || markdown.range(of: #"src\s*=\s*["'](?![a-zA-Z][a-zA-Z0-9+.-]*:|/)"#, options: .regularExpression) != nil
    }

    private static func path(of url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func resolve(_ path: String) -> URL? {
        let stored = UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        guard let data = stored[path] else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            var all = stored
            all[path] = fresh
            UserDefaults.standard.set(all, forKey: bookmarksKey)
        }
        return url
    }

    #if DEBUG
    /// Tests: whether a folder counts as readable (a simulator app can read its own temporary
    /// folders, so a file-only grant can't be had there).
    static var readableForTesting: ((URL) -> Bool)?
    #endif
}
