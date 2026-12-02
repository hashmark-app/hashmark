import Foundation
import HashmarkCore
import QuickLook
import UIKit
import UniformTypeIdentifiers

/// Files Quick Look for a Markdown document: the same page the reader shows.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let markdown = (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
        let html = IOSQuickLookPage.html(markdown: markdown, title: url.deletingPathExtension().lastPathComponent)
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 390, height: 844)) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            return Data(html.utf8)
        }
        return reply
    }
}
