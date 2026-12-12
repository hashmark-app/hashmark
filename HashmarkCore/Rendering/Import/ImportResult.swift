import Foundation

public struct ImportResult: Equatable, Sendable {
    public let markdown: String
    public let notes: [Note]

    public init(markdown: String, notes: [Note] = []) {
        self.markdown = markdown
        self.notes = notes
    }

    public enum Note: Equatable, Sendable {
        case noTextRecognized
        case skippedImages(Int)
        case skippedChapters(Int)
        case truncatedAtChapter(Int)
        case truncatedAtPage(Int)
    }
}

public enum ImportFailure: Error, Equatable, Sendable {
    case cancelled
    case unsupported
    case locked
    case drm
    case tooLarge
    case zipBomb
    case zipLimits
    case corrupt
    case empty
    case pagesUnsupported
    case recognitionFailed
    case encrypted
}

extension ImportFailure: LocalizedError {
    public var recoverySuggestion: String? {
        guard self == .pagesUnsupported else { return nil }
        return NSLocalizedString("Export from Pages as Word (File ▸ Export To ▸ Word), then import.",
                                 tableName: "Import", bundle: Bundle(for: ZipReader.self),
                                 comment: "How to import a Pages document")
    }
}
