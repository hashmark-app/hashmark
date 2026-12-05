import HashmarkCore
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Mermaid diagrams are drawn (in a hidden, locked-down web view) rather than shown as code.
        DiagramCache.shared.isRenderingAvailable = true
        return true
    }

    /// The menu bar (iPad): File ▸ Save (⌘S), and View ▸ Edit, Split, Preview (⌘1–3). Bold and
    /// Italic (⌘B, ⌘I) are the system's Format menu items; the editor writes Markdown for them.
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        let commands = ReaderViewController.documentKeyCommands()
        builder.insertChild(UIMenu(options: .displayInline, children: [commands[0]]), atEndOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: Array(commands.dropFirst())), atStartOfMenu: .view)
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
    }
}
