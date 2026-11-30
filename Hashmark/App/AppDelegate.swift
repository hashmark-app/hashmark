import AppKit
import HashmarkCore

@main
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static func main() {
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
            UserDefaults.standard.set(env["MDR_FOCUS"] == "1", forKey: "FocusMode")
            UserDefaults.standard.set(env["MDR_TYPEWRITER"] == "1", forKey: "TypewriterMode")
            UserDefaults.standard.set(env["MDR_THEME"] ?? "github", forKey: "PreviewTheme")
            UserDefaults.standard.set(env["MDR_FRONT_MATTER"] == "1", forKey: "ShowFrontMatter")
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
            }
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        ProcessInfo.processInfo.environment["MDR_OPEN_FILE"] == nil && ProcessInfo.processInfo.environment["HASHMARK_SELFTEST"] == nil
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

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
}
