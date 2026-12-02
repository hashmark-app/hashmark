import Foundation
import HashmarkCore
import OSLog
import QuickLook
import UIKit
import UniformTypeIdentifiers
import WebKit

/// `log stream --predicate 'subsystem == "com.toddw.Hashmark.QuickLook"'` shows each preview.
let previewLog = Logger(subsystem: "com.toddw.Hashmark.QuickLook", category: "preview")

/// Files Quick Look for a Markdown document: the same page the reader shows.
/// A long file is drawn from its first 64 KB so a 1 MB note stays inside the preview limit.
/// The view is what Files shows. The HTML reply is there for hosts that ask for data.
final class PreviewProvider: UIViewController, QLPreviewingController {
    private var page: String?

    func preparePreviewOfFile(at url: URL) async throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let text = data.count <= 65_536
            ? ((try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self))
            : String(decoding: data.prefix(65_536), as: UTF8.self)
        let markdown = String(text.prefix(32_000))
        let html = IOSQuickLookPage.html(markdown: markdown, title: url.deletingPathExtension().lastPathComponent, eagerMathLimit: 8)
        logPeak(bytes: data.count)
        page = html
        await MainActor.run { show(html) }
    }

    private func show(_ html: String) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        view.addSubview(webView)
        webView.loadHTMLString(html, baseURL: nil)
    }

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let text = data.count <= 65_536
            ? ((try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self))
            : String(decoding: data.prefix(65_536), as: UTF8.self)
        let markdown = String(text.prefix(32_000))
        let html = IOSQuickLookPage.html(markdown: markdown, title: url.deletingPathExtension().lastPathComponent, eagerMathLimit: 8)
        logPeak(bytes: data.count)
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 390, height: 844)) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            return Data(html.utf8)
        }
        return reply
    }

    private func logPeak(bytes: Int) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let peakMB = Double(info.ledger_phys_footprint_peak) / 1_048_576
        let nowMB = Double(info.phys_footprint) / 1_048_576
        previewLog.notice("preview drawn, \(bytes, privacy: .public) bytes, peak \(peakMB, privacy: .public) MB, now \(nowMB, privacy: .public) MB")
    }
}
