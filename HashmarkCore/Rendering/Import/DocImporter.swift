import AppKit

// App Store sandbox spike (spec 6.8 / bottleneck B3) is UNVERIFIED.
// NSAttributedString(.docFormat) may need system helpers that the sandbox blocks.
// If the spike fails, fall back to the same "export as DOCX" message used for .pages.
public enum DocImporter {
    public static func convert(_ data: Data) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        guard let attributed = NSAttributedString(
            docFormat: data,
            documentAttributes: nil
        ), attributed.length > 0 else {
            return .failure(.corrupt)
        }
        return HTMLToMarkdown.convertForImport(attributed: attributed)
            .map { ImportResult(markdown: $0) }
            .mapError { failure in
                switch failure {
                case .empty: return .empty
                case .inputTooLarge: return .tooLarge
                case .parseError: return .corrupt
                }
            }
    }
}
