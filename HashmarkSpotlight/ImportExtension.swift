import CoreSpotlight
import Foundation
import HashmarkCore
import OSLog

final class ImportExtension: CSImportExtension {
    private static let log = Logger(subsystem: "com.toddw.Hashmark.Spotlight", category: "import")

    override func update(_ attributes: CSSearchableItemAttributeSet, forFileAt contentURL: URL) throws {
        Self.log.notice("indexing \(contentURL.lastPathComponent, privacy: .public)")
        let data = try Data(contentsOf: contentURL, options: .mappedIfSafe)
        let markdown = try TextDecoding.decode(data)
        let metadata = SpotlightMetadata(markdown: markdown, fileURL: contentURL)
        metadata.apply(to: attributes)
    }
}
