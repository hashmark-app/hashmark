import Foundation

public struct ImportResult: Equatable, Sendable {
    public let markdown: String
    public let notes: [Note]

    public init(markdown: String, notes: [Note] = []) {
        self.markdown = markdown
        self.notes = notes
    }

    public enum Note: Equatable, Sendable {
        case skippedImages(Int)
        case skippedChapters(Int)
        case truncatedAtPage(Int)
    }
}

public enum ImportFailure: Error, Equatable, Sendable {
    case unsupported
    case locked
    case drm
    case tooLarge
    case zipBomb
    case zipLimits
    case corrupt
    case empty
    case pagesUnsupported
    case encrypted
}
