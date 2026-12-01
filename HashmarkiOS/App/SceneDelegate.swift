import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var browser: DocumentBrowserViewController? { window?.rootViewController as? DocumentBrowserViewController }

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = DocumentBrowserViewController()
        if let style = TestHooks.interfaceStyle { window.overrideUserInterfaceStyle = style }
        window.makeKeyAndVisible()
        self.window = window
        if let sample = TestHooks.sampleDocumentURL() {
            browser?.presentDocument(at: sample, animated: false)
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
