import Foundation
import HashmarkCore
import QuickLookUI
import UniformTypeIdentifiers

/// Finder Quick Look (space bar) for markdown files: the rendered document.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let markdown = try TextDecoding.decode(data)
        let (html, attachments) = QuickLookHTML.build(markdown: markdown, title: url.lastPathComponent,
                                                      directory: url.deletingLastPathComponent())
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 860, height: 1100)) { reply in
            reply.stringEncoding = .utf8
            reply.title = url.lastPathComponent
            reply.attachments = attachments.mapValues { QLPreviewReplyAttachment(data: $0.data, contentType: $0.contentType) }
            return Data(html.utf8)
        }
        return reply
    }
}
