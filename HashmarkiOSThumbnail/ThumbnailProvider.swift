import HashmarkCore
import OSLog
import QuickLookThumbnailing
import UIKit

/// `log stream --predicate 'subsystem == "com.toddw.Hashmark.Thumbnail"'` shows each request.
let thumbnailLog = Logger(subsystem: "com.toddw.Hashmark.Thumbnail", category: "thumbnail")

/// Files thumbnails for Markdown: the start of the rendered page, light or dark with the system.
/// The icon is the first 2,000 characters. Rendering 8,000 characters of a 1 MB file peaked
/// at 23.6 MB in this extension. The published thumbnail jetsam cap is about 32 MB.
final class ThumbnailProvider: QLThumbnailProvider {
    override init() {
        super.init()
        thumbnailLog.notice("provider started")
    }

    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        thumbnailLog.notice("thumbnail requested, \(Int(request.maximumSize.width), privacy: .public) pt, file \(request.fileURL.lastPathComponent, privacy: .public)")
        let markdown: String
        do {
            let data = try Data(contentsOf: request.fileURL, options: .mappedIfSafe)
            let text = data.count <= 1_048_576
                ? ((try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self))
                : String(decoding: data.prefix(65_536), as: UTF8.self)
            markdown = String(text.prefix(2_000))
        } catch {
            handler(nil, error)
            return
        }
        let html = IOSQuickLookPage.html(
            markdown: markdown,
            title: request.fileURL.deletingPathExtension().lastPathComponent,
            eagerMathLimit: 0
        )
        let size = request.maximumSize
        let scale = request.scale
        DispatchQueue.main.async {
            IOSQuickLookPage.snapshot(html: html, size: size, scale: scale) { image in
                var info = task_vm_info_data_t()
                var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
                let result = withUnsafeMutablePointer(to: &info) {
                    $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                    }
                }
                if result == KERN_SUCCESS {
                    let peakMB = Double(info.ledger_phys_footprint_peak) / 1_048_576
                    let nowMB = Double(info.phys_footprint) / 1_048_576
                    thumbnailLog.notice("page drawn, peak \(peakMB, privacy: .public) MB, now \(nowMB, privacy: .public) MB")
                }
                let reply = QLThumbnailReply(contextSize: size, currentContextDrawing: {
                    if let image {
                        image.draw(in: CGRect(origin: .zero, size: size))
                    } else {
                        IOSQuickLookPage.drawPlain(markdown, in: CGRect(origin: .zero, size: size))
                    }
                    return true
                })
                handler(reply, nil)
            }
        }
    }
}
