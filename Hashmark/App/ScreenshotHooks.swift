import AppKit
import Quartz

/// UI-testing hooks for the website screenshots (HashmarkUITests/SiteShotsUITests.swift): system
/// UI shown from inside Hashmark, so it takes the appearance the test sets (MDR_APPEARANCE)
/// whatever the Mac's appearance is.
///
/// - MDR_QUICK_LOOK=1: the system Quick Look panel for the opened document (drawn by Hashmark's
///   Quick Look extension, as Finder's space bar shows it).
///
/// Only with MDR_UI_TESTING=1.
final class ScreenshotHooks: NSObject, QLPreviewPanelDataSource {
    static let shared = ScreenshotHooks()
    private var url: URL?

    static func run(for url: URL) {
        let env = ProcessInfo.processInfo.environment
        guard env["MDR_UI_TESTING"] == "1" else { return }
        if env["MDR_QUICK_LOOK"] == "1" { shared.showQuickLook(url) }
    }

    private func showQuickLook(_ url: URL) {
        self.url = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! { url as NSURL? }
}
