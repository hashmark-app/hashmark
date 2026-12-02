import AppKit
import CoreSpotlight
import HashmarkCore
import UniformTypeIdentifiers

/// Indexes documents Hashmark has opened, and the recent-files list, so Spotlight can find them
/// by the first heading and by the text. The activity type is what continue-user-activity opens.
enum DocumentSpotlight {
    static let activityType = "com.toddw.Hashmark.open-document"
    /// Core Spotlight items for files Hashmark indexed. Distinct from the system's own .md index.
    static let domainIdentifier = "com.toddw.Hashmark.documents"

    /// The searchable item for one file. Tests read this; `index` sends it to Spotlight.
    static func item(url: URL, markdown: String) -> CSSearchableItem {
        let title = DocumentIndex.title(of: markdown, fileName: url.lastPathComponent)
        let attributes = CSSearchableItemAttributeSet(contentType: .plainText)
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = url.lastPathComponent
        attributes.textContent = DocumentIndex.spotlightContent(markdown)
        attributes.contentURL = url
        attributes.relatedUniqueIdentifier = url.path
        return CSSearchableItem(uniqueIdentifier: url.path, domainIdentifier: domainIdentifier, attributeSet: attributes)
    }

    /// Indexes one file. No-ops for an untitled document, and never reads more than the cap.
    static func index(url: URL, markdown: String) {
        guard url.isFileURL, !url.path.isEmpty else { return }
        let item = item(url: url, markdown: markdown)
        item.expirationDate = Date.distantFuture
        CSSearchableIndex.default().indexSearchableItems([item]) { _ in }
    }

    /// Drops a file Hashmark no longer has (deleted, or cleared from Recents).
    static func remove(url: URL) {
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [url.path]) { _ in }
    }

    /// Reindexes every recent file that is still on disk. Called at launch, off the first frame.
    static func indexRecentFiles() {
        let urls = NSDocumentController.shared.recentDocumentURLs
        DispatchQueue.global(qos: .utility).async {
            var items: [CSSearchableItem] = []
            for url in urls {
                guard let data = try? Data(contentsOf: url) else { continue }
                let text = (try? TextDecoding.decode(data)) ?? String(decoding: data, as: UTF8.self)
                let title = DocumentIndex.title(of: text, fileName: url.lastPathComponent)
                let attributes = CSSearchableItemAttributeSet(contentType: .plainText)
                attributes.title = title
                attributes.displayName = title
                attributes.contentDescription = url.lastPathComponent
                attributes.textContent = DocumentIndex.spotlightContent(text)
                attributes.contentURL = url
                attributes.relatedUniqueIdentifier = url.path
                items.append(CSSearchableItem(uniqueIdentifier: url.path, domainIdentifier: domainIdentifier, attributeSet: attributes))
            }
            guard !items.isEmpty else { return }
            CSSearchableIndex.default().indexSearchableItems(items) { _ in }
        }
    }

    /// The activity Spotlight and Handoff resume to open this file.
    static func activity(for url: URL, title: String) -> NSUserActivity {
        let activity = NSUserActivity(activityType: activityType)
        activity.title = title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = true
        activity.persistentIdentifier = url.path
        activity.targetContentIdentifier = url.path
        activity.userInfo = ["url": url.path]
        activity.requiredUserInfoKeys = ["url"]
        let item = CSSearchableItemAttributeSet(contentType: .plainText)
        item.title = title
        item.contentURL = url
        item.relatedUniqueIdentifier = url.path
        activity.contentAttributeSet = item
        return activity
    }

    /// The file a resumed activity points at, if it is one of ours.
    static func url(from activity: NSUserActivity) -> URL? {
        guard activity.activityType == activityType else { return nil }
        if let path = activity.userInfo?["url"] as? String, !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return activity.contentAttributeSet?.contentURL
    }
}
