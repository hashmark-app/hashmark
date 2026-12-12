import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var browser: DocumentBrowserViewController? { window?.rootViewController as? DocumentBrowserViewController }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = DocumentBrowserViewController()
        // The whole scene, not just the window: a window override doesn't reach the sidebar's bar.
        if let style = TestHooks.interfaceStyle { scene.traitOverrides.userInterfaceStyle = style }
        window.makeKeyAndVisible()
        self.window = window
        if let newest = TestHooks.newestNewDocumentURL() {
            browser?.presentDocument(at: newest)
        } else if let sample = TestHooks.sampleDocumentURL() {
            browser?.presentDocument(at: sample, animated: false, mode: TestHooks.initialMode)
        } else if let context = connectionOptions.urlContexts.first {
            open(context)
        }
    }

    /// A document sent from another app (share sheet, "Open in Hashmark") or tapped in Files.
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        if let context = contexts.first { open(context) }
    }

    private func open(_ context: UIOpenURLContext) {
        guard context.url.isFileURL, let browser else { return }
        browser.revealDocument(at: context.url, importIfNeeded: !context.options.openInPlace) { url, error in
            if let url { browser.presentDocument(at: url) } else { browser.showOpenError(error) }
        }
    }
}
