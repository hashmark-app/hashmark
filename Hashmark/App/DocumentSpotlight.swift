import AppKit
import CoreSpotlight
import HashmarkCore
import UniformTypeIdentifiers

/// Indexes documents Hashmark has opened so Spotlight can find them by the first heading and by
/// the text (Core Spotlight keeps the items between launches). The activity type is what
/// continue-user-activity opens.
enum DocumentSpotlight {
    static let activityType = "com.toddw.Hashmark.open-document"
    /// Core Spotlight items for files Hashmark indexed. Distinct from the system's own .md index.
    static let domainIdentifier = "com.toddw.Hashmark.documents"

    /// Where titles are worked out and items sent: background QoS, one at a time.
    static let queue = DispatchQueue(label: "com.toddw.Hashmark.spotlight", qos: .background)
    /// Files indexed this session, by path, with the modification date they were indexed at.
    /// Touched only on `queue`.
    private static var indexed: [String: Date] = [:]

    /// The searchable item for one file. Tests read this; `index` sends it to Spotlight.
    static func item(url: URL, markdown: String, title: String? = nil) -> CSSearchableItem {
        let title = title ?? DocumentIndex.title(of: markdown, fileName: url.lastPathComponent)
        let attributes = CSSearchableItemAttributeSet(contentType: .plainText)
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = url.lastPathComponent
        attributes.textContent = DocumentIndex.spotlightContent(markdown)
        attributes.contentURL = url
        attributes.relatedUniqueIdentifier = url.path
        return CSSearchableItem(uniqueIdentifier: url.path, domainIdentifier: domainIdentifier, attributeSet: attributes)
    }

    /// Indexes one file, unless this session already indexed it unchanged. Call on `queue`.
    /// Returns whether an item was sent.
    @discardableResult
    static func index(url: URL, markdown: String, title: String? = nil) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        guard url.isFileURL, !url.path.isEmpty else { return false }
        // From the file system each time (a URL caches its resource values).
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        if let modified, indexed[url.path] == modified { return false }
        let item = item(url: url, markdown: markdown, title: title)
        item.expirationDate = Date.distantFuture
        CSSearchableIndex.default().indexSearchableItems([item]) { _ in }
        if let modified { indexed[url.path] = modified }
        return true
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

    /// The file a resumed activity points at, if it is one of ours: Handoff's open-document
    /// activity, or a click on one of our items in Spotlight (whose identifier is the path).
    static func url(from activity: NSUserActivity) -> URL? {
        switch activity.activityType {
        case activityType:
            if let path = activity.userInfo?["url"] as? String, !path.isEmpty {
                return URL(fileURLWithPath: path)
            }
            return activity.contentAttributeSet?.contentURL
        case CSSearchableItemActionType:
            guard let path = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                  path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path)
        default:
            return nil
        }
    }
}
