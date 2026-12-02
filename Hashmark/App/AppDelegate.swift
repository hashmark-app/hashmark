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
        CLIServer.shared.start() // the `hashmark` command can reach the app from here on
        // Services ▸ New Markdown Note from Selection calls `newMarkdownNoteFromSelection` here
        // (Info.plist `NSServices`). Set before launch finishes: a service can launch the app.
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
            NSDocumentController.shared.openDocument(withContentsOf: URL(fileURLWithPath: path), display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
                ScreenshotHooks.run(for: URL(fileURLWithPath: path))
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["MDR_OPEN_FILE"] == nil && environment["HASHMARK_SELFTEST"] == nil
            && environment[CLIChannel.backgroundLaunchVariable] == nil
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Spotlight and Handoff resume here. The activity names the file; the document controller opens it.
    func application(_ application: NSApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard let url = DocumentSpotlight.url(from: userActivity) else { return false }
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

    @objc func openFolder(_ sender: Any?) {
        FolderOpener.chooseAndOpen()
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
        if menuItem.action == #selector(installCommandLineTool(_:)) {
            menuItem.title = CLIInstaller.isInstalled ? "Command Line Tool Installed" : "Install Command Line Tool…"
            return !CLIInstaller.isInstalled
        }
        if menuItem.action == #selector(uninstallCommandLineTool(_:)) { return CLIInstaller.linkIsHashmarks }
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
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
           url.pathExtension.isEmpty || url.pathExtension.lowercased() != "textbundle" {
            FolderOpener.open(url) { completionHandler($0, false, nil) }
            return
        }
        super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
    }
}
