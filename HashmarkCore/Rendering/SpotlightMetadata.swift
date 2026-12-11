import CoreSpotlight
import Foundation

// Search priority (highest → lowest):
//   1. title / displayName — the first heading or front matter title/name
//   2. keywords            — tags
//   3. kind                — searchable-by-default custom attribute
//   4. authorNames         — agent
//   5. contentModificationDate — updated (date range queries)

public struct SpotlightMetadata {

    public let title: String
    public let textContent: String
    public let keywords: [String]?
    public let authorNames: [String]?
    public let contentDescription: String?
    public let contentCreationDate: Date?
    public let contentModificationDate: Date?
    public let kind: String?
    public let schema: String?
    public let source: String?
    public let lastSource: String?
    public let confidence: String?
    public let skill: String?
    public let enabled: Bool?

    public init(markdown: String, fileURL: URL) {
        let preprocessed = MarkdownPreprocessor.process(markdown, nonce: "spotlight000")
        let entries = preprocessed.frontMatter.flatMap { FrontMatterParser.parse($0) }
        let values = Self.valueMap(entries)

        let fmTitle = [values?["title"], values?["name"]].compactMap { $0 }.first { !$0.isEmpty }
        self.title = fmTitle
            ?? DocumentIndex.title(of: markdown, fileName: fileURL.lastPathComponent)

        self.textContent = DocumentIndex.spotlightContent(Self.body(of: markdown, frontMatter: preprocessed.frontMatter))

        if let entry = entries?.first(where: { $0.key == "tags" }) {
            switch entry.value {
            case .scalar(let s): self.keywords = s.isEmpty ? nil : [s]
            case .list(let items): self.keywords = items.isEmpty ? nil : items
            case .block: self.keywords = nil
            }
        } else {
            self.keywords = nil
        }

        self.authorNames = values?["agent"].map { [$0] }
        self.contentDescription = values?["description"]
        self.contentCreationDate = values?["created"].flatMap { FrontMatterDateFormatter.date(from: $0) }
        self.contentModificationDate = values?["updated"].flatMap { FrontMatterDateFormatter.date(from: $0) }
        self.kind = values?["kind"]
        self.schema = values?["schema"]
        self.source = values?["source"]
        self.lastSource = values?["last_source"]
        self.confidence = values?["confidence"]
        self.skill = values?["skill"]

        if let enabledString = values?["enabled"] {
            let lower = enabledString.lowercased()
            self.enabled = lower == "true" || lower == "yes" || lower == "1"
        } else {
            self.enabled = nil
        }
    }

    // MARK: - Custom attribute key names

    public static let kindKeyName = "com_toddw_hashmark_kind"
    public static let schemaKeyName = "com_toddw_hashmark_schema"
    public static let sourceKeyName = "com_toddw_hashmark_source"
    public static let lastSourceKeyName = "com_toddw_hashmark_last_source"
    public static let confidenceKeyName = "com_toddw_hashmark_confidence"
    public static let skillKeyName = "com_toddw_hashmark_skill"
    public static let enabledKeyName = "com_toddw_hashmark_enabled"

    // MARK: - Custom attribute keys

    public static let kindKey = CSCustomAttributeKey(
        keyName: kindKeyName,
        searchable: true, searchableByDefault: true,
        unique: false, multiValued: false
    )!

    public static let schemaKey = CSCustomAttributeKey(
        keyName: schemaKeyName,
        searchable: false, searchableByDefault: false,
        unique: false, multiValued: false
    )!

    public static let sourceKey = CSCustomAttributeKey(
        keyName: sourceKeyName,
        searchable: true, searchableByDefault: false,
        unique: false, multiValued: false
    )!

    public static let lastSourceKey = CSCustomAttributeKey(
        keyName: lastSourceKeyName,
        searchable: true, searchableByDefault: false,
        unique: false, multiValued: false
    )!

    public static let confidenceKey = CSCustomAttributeKey(
        keyName: confidenceKeyName,
        searchable: true, searchableByDefault: true,
        unique: false, multiValued: false
    )!

    public static let skillKey = CSCustomAttributeKey(
        keyName: skillKeyName,
        searchable: true, searchableByDefault: true,
        unique: false, multiValued: false
    )!

    public static let enabledKey = CSCustomAttributeKey(
        keyName: enabledKeyName,
        searchable: false, searchableByDefault: false,
        unique: false, multiValued: false
    )!

    // MARK: - Importer attributes

    public var importerAttributes: [String: Any] {
        var dict: [String: Any] = [
            kMDItemTitle as String: title,
            kMDItemDisplayName as String: title,
            kMDItemTextContent as String: textContent,
        ]
        if let keywords { dict[kMDItemKeywords as String] = keywords }
        if let authorNames { dict[kMDItemAuthors as String] = authorNames }
        if let contentDescription { dict[kMDItemDescription as String] = contentDescription }
        if let contentCreationDate { dict[kMDItemContentCreationDate as String] = contentCreationDate }
        if let contentModificationDate { dict[kMDItemContentModificationDate as String] = contentModificationDate }
        if let kind { dict[Self.kindKeyName] = kind as NSString }
        if let schema {
            if let intValue = Int(schema) {
                dict[Self.schemaKeyName] = NSNumber(value: intValue)
            } else {
                dict[Self.schemaKeyName] = schema as NSString
            }
        }
        if let source { dict[Self.sourceKeyName] = source as NSString }
        if let lastSource { dict[Self.lastSourceKeyName] = lastSource as NSString }
        if let confidence { dict[Self.confidenceKeyName] = confidence as NSString }
        if let skill { dict[Self.skillKeyName] = skill as NSString }
        if let enabled { dict[Self.enabledKeyName] = NSNumber(value: enabled) }
        return dict
    }

    // MARK: - Apply

    public func apply(to attributes: CSSearchableItemAttributeSet) {
        attributes.title = title
        attributes.displayName = title
        attributes.textContent = textContent
        attributes.keywords = keywords
        attributes.authorNames = authorNames
        attributes.contentDescription = contentDescription
        if let contentCreationDate { attributes.contentCreationDate = contentCreationDate }
        if let contentModificationDate { attributes.contentModificationDate = contentModificationDate }
        if let kind { attributes.setValue(kind as NSString, forCustomKey: Self.kindKey) }
        if let schema {
            if let intValue = Int(schema) {
                attributes.setValue(NSNumber(value: intValue), forCustomKey: Self.schemaKey)
            } else {
                attributes.setValue(schema as NSString, forCustomKey: Self.schemaKey)
            }
        }
        if let source { attributes.setValue(source as NSString, forCustomKey: Self.sourceKey) }
        if let lastSource { attributes.setValue(lastSource as NSString, forCustomKey: Self.lastSourceKey) }
        if let confidence { attributes.setValue(confidence as NSString, forCustomKey: Self.confidenceKey) }
        if let skill { attributes.setValue(skill as NSString, forCustomKey: Self.skillKey) }
        if let enabled { attributes.setValue(NSNumber(value: enabled), forCustomKey: Self.enabledKey) }
    }

    // MARK: - Private

    private static func valueMap(_ entries: [FrontMatterEntry]?) -> [String: String]? {
        guard let entries else { return nil }
        var map: [String: String] = [:]
        for entry in entries {
            if case .scalar(let s) = entry.value { map[entry.key] = s }
        }
        return map
    }

    /// The source with the front matter block removed: the same lines MarkdownPreprocessor
    /// recognized (the opening fence, its body, the closing fence), taken from the original text
    /// so math and other preprocessing placeholders never reach the index.
    static func body(of markdown: String, frontMatter: String?) -> String {
        guard let frontMatter else { return markdown }
        let skip = frontMatter.split(separator: "\n", omittingEmptySubsequences: false).count + 2
        var index = markdown.startIndex
        var lines = 0
        while lines < skip, index < markdown.endIndex {
            if markdown[index].isNewline { lines += 1 }
            index = markdown.index(after: index)
        }
        return String(markdown[index...].drop(while: \.isNewline))
    }
}
