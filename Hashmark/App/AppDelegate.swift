import AppKit
import HashmarkCore

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static func main() {
        // Test runs keep their own preferences, apart from the real ones (before anything reads one).
        if isRunningTests { TestDefaults.isolate() }
        OpenTrace.begin("process start")
        if isRunningTests {
            // Never block a test host with "reopen windows?" after a previous run crashed.
            UserDefaults.standard.set(true, forKey: "ApplePersistenceIgnoreState")
            UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        _ = DocumentController.shared // Install our controller before AppKit creates the default one.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private var isUITesting: Bool { ProcessInfo.processInfo.environment["MDR_UI_TESTING"] == "1" }

    func applicationWillFinishLaunching(_ notification: Notification) {
        OpenTrace.mark("will finish launching")
        #if DEBUG || HASHMARK_DIRECT
        // The `hashmark` command can reach the app from here on. Only builds that embed the
        // command (Debug, the direct download) listen for it: the App Store app ships without it
        // (docs/cli-json.md).
        CLIServer.shared.start()
        #endif
        // A Services request can launch the app, so install its provider before launch finishes.
        NSApp.servicesProvider = self
        LegacyMigration.run()
        OpenTrace.mark("migration")
        DiagramCache.shared.isRenderingAvailable = true
        // highlight.js and KaTeX load on demand, as a document that needs them opens
        // (MarkdownDocument.read).
        NSApp.mainMenu = MainMenu.build()
        if isUITesting {
            UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
            if let mode = ProcessInfo.processInfo.environment["MDR_VIEW_MODE"], let raw = Int(mode) {
                UserDefaults.standard.set(raw, forKey: "ViewMode")
            }
            UserDefaults.standard.set(ProcessInfo.processInfo.environment["MDR_REMOTE_MEDIA"] == "1", forKey: "AllowRemoteImages")
            let env = ProcessInfo.processInfo.environment
            UserDefaults.standard.set(env["MDR_VIM"] == "1", forKey: "VimMode")
            UserDefaults.standard.set(env["MDR_SIDEBAR"] == "1", forKey: "ShowSidebar")
            // The sidebar's tab is remembered too; without this a run started on whichever tab
            // the last one left (MDR_SIDEBAR_TAB=files: the Files tab).
            UserDefaults.standard.set(env["MDR_SIDEBAR_TAB"] == "files" ? 1 : 0, forKey: "SidebarTab")
            UserDefaults.standard.set(env["MDR_FOCUS"] == "1", forKey: "FocusMode")
            UserDefaults.standard.set(env["MDR_TYPEWRITER"] == "1", forKey: "TypewriterMode")
            UserDefaults.standard.set(env["MDR_THEME"] ?? "github", forKey: "PreviewTheme")
            UserDefaults.standard.set(env["MDR_FRONT_MATTER"] == "1", forKey: "ShowFrontMatter")
            // MDR_APPEARANCE=light|dark: whatever the system's appearance is at the time.
            switch env["MDR_APPEARANCE"] {
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            default: break
            }
        }
        // Start WebKit now, before a document's window: its web content process launches while
        // the window is built, and the window doesn't freeze creating it after it appears.
        PreviewPool.prewarm()
        OpenTrace.mark("preview prewarmed")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        OpenTrace.mark("did finish launching")
        // A document being opened at launch creates its preview (and then the spare)
        // after its window is on screen. If none opens, warm up a spare shortly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if NSDocumentController.shared.documents.isEmpty { PreviewPool.prewarm() }
        }
        ReviewPrompt.requestIfDue()
        #if HASHMARK_AUDIT
        PerfAudit.runIfRequested()
        #endif
        #if DEBUG
        LiveReloadSelfTest.runIfRequested()
        #endif
        if let path = ProcessInfo.processInfo.environment["MDR_OPEN_FILE"] {
            let url = URL(fileURLWithPath: path)
            // A path in the environment is not a sandbox grant. begin uses a bookmark if a
            // previous launch stored one; a UI test's temp file has none, and the open fails.
            // That failure is recorded (docs/sandbox.md), not papered over with a temporary exception.
            SandboxAccess.begin(url)
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
                ScreenshotHooks.run(for: url)
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        CLIChannel.shouldOpenUntitledFile(environment: ProcessInfo.processInfo.environment)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Spotlight and Handoff resume here. The activity names the file; the document controller opens it.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard let url = DocumentSpotlight.url(from: userActivity) else { return false }
        SandboxAccess.begin(url)
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error { NSApp.presentError(error) }
        }
        return true
    }

    @objc func openQuickly(_ sender: Any?) {
        QuickOpenController.shared.show()
    }

    @objc func showAbout(_ sender: Any?) { Support.showAboutPanel() }
    @objc func sendFeedback(_ sender: Any?) { Support.sendFeedback() }
    @objc func reportProblem(_ sender: Any?) { Support.reportProblem() }
    @objc func openGitHub(_ sender: Any?) { Support.openRepository() }

    @objc func importDocuments(_ sender: Any?) { ImportCoordinator.chooseFiles() }

    @objc func openFolder(_ sender: Any?) {
        FolderOpener.chooseAndOpen()
    }

    @objc func newFromClipboard(_ sender: Any?) {
        let pb = NSPasteboard.general
        var text: String?
        if let plain = pb.string(forType: .string), MarkdownSniffer.looksLikeMarkdown(plain) {
            text = plain
        } else if let html = pb.string(forType: .html), HTMLToMarkdown.isRich(html) {
            text = HTMLToMarkdown.convert(html)
        } else if !(pb.types ?? []).contains(.html), let rtf = pb.data(forType: .rtf) {
            text = HTMLToMarkdown.convert(rtf: rtf)
        }
        if text == nil { text = pb.string(forType: .string) }
        guard let text, !text.isEmpty else { NSSound.beep(); return }
        SelectionService.openNote(with: text)
    }

    @objc func installCommandLineTool(_ sender: Any?) { CLIInstaller.install() }
    @objc func uninstallCommandLineTool(_ sender: Any?) { CLIInstaller.uninstall() }

    @objc func makeDefaultMarkdownApp(_ sender: Any?) {
        DefaultAppPrompt.makeDefault()
    }

    @objc func showCommandPalette(_ sender: Any?) {
        CommandPaletteController.shared.show()
    }

    @objc func openThemesFolder(_ sender: Any?) {
        NSWorkspace.shared.open(PreviewThemes.prepareThemesFolder())
    }

    @objc func toggleVimMode(_ sender: Any?) {
        AppSettings.vimMode.toggle()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleVimMode(_:)) {
            menuItem.state = AppSettings.vimMode ? .on : .off
        }
        if menuItem.action == #selector(installCommandLineTool(_:)) { return CLIInstaller.validateInstall(menuItem) }
        if menuItem.action == #selector(uninstallCommandLineTool(_:)) { return CLIInstaller.validateUninstall(menuItem) }
        if menuItem.action == #selector(newFromClipboard(_:)) {
            let pb = NSPasteboard.general
            return pb.availableType(from: [.string, .html, .rtf]) != nil
        }
        return true
    }

    @objc func showMarkdownReference(_ sender: Any?) {
        guard let url = Bundle.main.url(forResource: "Welcome", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            (document as? MarkdownDocument)?.setInitialText(text)
        } catch {
            NSApp.presentError(error)
        }
    }
}

/// Access to files the user already chose, kept across launches.
///
/// Opening a file (the Open panel, Finder, Spotlight, Shortcuts, or a document restored by
/// AppKit) grants access for this process. A bookmark is what makes Open Recent and the next
/// launch able to read it again.
///
/// Opening one file grants that file only, not its folder. Related files beside the document
/// (images/ and videos/, local images in the preview, the Files sidebar, search across files)
/// need the folder: `requestFolder` asks for it with an Open panel, and the grant is kept as a
/// bookmark. A folder opened with File ▸ Open Folder… is already a grant.
enum SandboxAccess {
    private static let key = "SecurityScopedBookmarks"
    /// Resolved URLs kept alive for the process. Stopping one drops access to that file.
    private static var open: [String: URL] = [:]

    /// Remembers `url` and starts using the bookmark now, so a later read in this process
    /// (a recent file, a sibling image) does not depend on the original grant still being held.
    static func remember(_ url: URL) {
        guard url.isFileURL, !url.path.isEmpty else { return }
        let scoped = url.resolvingSymlinksInPath().standardizedFileURL
        store(bookmark(for: scoped), path: scoped.path)
        // The folder covers images/ and videos/ beside the file, and a rename of the file
        // inside that folder. A file at the volume root has no parent worth bookmarking.
        let folder = scoped.deletingLastPathComponent()
        if folder.path != scoped.path {
            store(bookmark(for: folder), path: folder.path)
        }
        _ = begin(scoped)
    }

    private static var pending: Set<URL> = []

    /// `remember`, a moment later and once per file: never on the path that opens a window.
    static func rememberSoon(_ url: URL) {
        guard isSandboxed, url.isFileURL, pending.insert(url.standardizedFileURL).inserted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            pending.remove(url.standardizedFileURL)
            remember(url)
        }
    }

    /// Starts security-scoped access for a file opened without a fresh user choice: Open Recent,
    /// window restore, or a path named by the command-line tool. True when the file can be read.
    @discardableResult
    static func begin(_ url: URL) -> Bool {
        let scoped = url.resolvingSymlinksInPath().standardizedFileURL
        if open[scoped.path] != nil { return true }
        // The file's own bookmark, or one for any folder that contains it.
        var candidate = scoped
        while true {
            if let resolved = resolve(path: candidate.path) {
                let started = open[candidate.path] != nil || resolved.startAccessingSecurityScopedResource()
                if started { open[candidate.path] = resolved; open[scoped.path] = resolved }
                return started || FileManager.default.isReadableFile(atPath: scoped.path)
            }
            // Up to the root, then stop ("/" has no parent; deletingLastPathComponent gives "/..").
            if candidate.pathComponents.count <= 1 { break }
            candidate = candidate.deletingLastPathComponent().standardizedFileURL
        }
        // Already inside a grant (the Open panel, or a test writing its own temp file).
        return FileManager.default.isReadableFile(atPath: scoped.path)
    }

    /// Whether this process can list `folder` (and so read and write beside the document).
    /// Always true outside the sandbox.
    static func canAccessFolder(_ folder: URL) -> Bool {
        guard isSandboxed else { return true }
        begin(folder)
        #if DEBUG
        // UI tests: the app and the test runner are signed by the same team, so the app can read
        // the runner's container and no folder there is ungranted. This one counts as ungranted
        // until it, or a folder containing it, is chosen in the Open panel.
        if let ungranted = ProcessInfo.processInfo.environment["HASHMARK_UITEST_UNGRANTED_FOLDER"] {
            let path = folder.resolvingSymlinksInPath().standardizedFileURL.path
            if path == URL(fileURLWithPath: ungranted).resolvingSymlinksInPath().standardizedFileURL.path {
                return panelGrants.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
            }
        }
        #endif
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
    }

    #if DEBUG
    /// Folders chosen in the Open panel during this run (for HASHMARK_UITEST_UNGRANTED_FOLDER).
    private static var panelGrants: Set<String> = []
    #endif

    /// Asks for `folder` with an Open panel (a sheet on `window`) and keeps the grant. Choosing a
    /// folder that contains it counts. Calls back with whether the folder can now be used.
    static func requestFolder(_ folder: URL, for window: NSWindow?, completion: @escaping (Bool) -> Void) {
        guard !canAccessFolder(folder) else { return completion(true) }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = folder
        panel.prompt = L10n.text("Allow Access")
        panel.message = L10n.format("Hashmark needs access to the folder “%@” to show the images beside this document, list its files and save pasted images there. Choose that folder and click Allow Access.", folder.lastPathComponent)
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let chosen = panel.url?.resolvingSymlinksInPath().standardizedFileURL else { return completion(false) }
            store(bookmark(for: chosen), path: chosen.path)
            if chosen.startAccessingSecurityScopedResource() { open[chosen.path] = chosen }
            #if DEBUG
            panelGrants.insert(chosen.path)
            #endif
            completion(canAccessFolder(folder))
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    /// Whether `markdown` points at files beside it: a relative image, video or link target.
    static func referencesLocalFiles(_ markdown: String) -> Bool {
        markdown.range(of: #"\]\(\s*<?(?![a-zA-Z][a-zA-Z0-9+.-]*:|#|/)[^)\s]"#, options: .regularExpression) != nil
            || markdown.range(of: #"src\s*=\s*["'](?![a-zA-Z][a-zA-Z0-9+.-]*:|/)"#, options: .regularExpression) != nil
    }

    /// Whether this process is running inside the App Sandbox.
    static var isSandboxed: Bool {
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    /// A bookmark AppKit can put in restorable state. Nil when this process cannot bookmark it.
    static func bookmark(for url: URL) -> Data? {
        let scoped = url.resolvingSymlinksInPath().standardizedFileURL
        return try? scoped.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func store(_ data: Data?, path: String) {
        guard let data else { return }
        var stored = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        stored[path] = data
        if stored.count > 64 {
            let keep = Set(NSDocumentController.shared.recentDocumentURLs.prefix(40).map(\.path))
            stored = stored.filter { keep.contains($0.key) || $0.key == path || keep.contains(URL(fileURLWithPath: $0.key).deletingLastPathComponent().path) }
        }
        UserDefaults.standard.set(stored, forKey: key)
    }

    private static func resolve(path: String) -> URL? {
        let stored = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        guard let data = stored[path] else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale, let fresh = bookmark(for: url) { store(fresh, path: path) }
        return url
    }
}

final class DocumentController: NSDocumentController {
    override var defaultType: String? { "net.daringfireball.markdown" }

    /// Files without a Markdown or text type (git's COMMIT_EDITMSG, a README with no extension)
    /// open as Markdown instead of failing; `hashmark` and EDITOR hand the app such files.
    override func typeForContents(of url: URL) throws -> String {
        if let type = try? super.typeForContents(of: url), documentClass(forType: type) != nil { return type }
        return "net.daringfireball.markdown"
    }

    /// A folder opens its README (or first Markdown file) with the Files sidebar.
    override func openDocument(withContentsOf url: URL, display displayDocument: Bool,
                               completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        switch ImportRoute.open(url) {
        case .convert:
            ImportCoordinator.start(url, display: displayDocument) { completionHandler($0, false, $1) }
        case .pages:
            ImportCoordinator.showPagesNote()
            completionHandler(nil, false, CocoaError(.userCancelled))
        case .folder:
            FolderOpener.open(url) { completionHandler($0, false, nil) }
        case .existing:
            super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
        }
    }
}
