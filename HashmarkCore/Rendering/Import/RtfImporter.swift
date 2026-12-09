import AppKit

public enum RtfImporter {
    public static func convert(_ data: Data) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        guard let attributed = NSAttributedString(rtf: data, documentAttributes: nil),
              attributed.length > 0 else {
            return .failure(.corrupt)
        }
        return HTMLToMarkdown.convertForImport(attributed: attributed)
            .map { ImportResult(markdown: $0) }
            .mapError(mapConversionFailure)
    }

    public static func convertRTFD(_ wrapper: FileWrapper) -> Result<ImportResult, ImportFailure> {
        guard let attributed = NSAttributedString(rtfdFileWrapper: wrapper, documentAttributes: nil),
              attributed.length > 0 else {
            return .failure(.corrupt)
        }

        var imageCount = 0
        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if value is NSTextAttachment { imageCount += 1 }
        }

        return HTMLToMarkdown.convertForImport(attributed: attributed)
            .map { md in
                var notes: [ImportResult.Note] = []
                if imageCount > 0 { notes.append(.skippedImages(imageCount)) }
                return ImportResult(markdown: md, notes: notes)
            }
            .mapError(mapConversionFailure)
    }

    public static func convertRTFDData(_ data: Data) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        guard let wrapper = FileWrapper(serializedRepresentation: data) else {
            return .failure(.corrupt)
        }
        return convertRTFD(wrapper)
    }

    private static func mapConversionFailure(_ failure: HTMLToMarkdown.ConversionFailure) -> ImportFailure {
        switch failure {
        case .empty: return .empty
        case .inputTooLarge: return .tooLarge
        case .parseError: return .corrupt
        }
    }
}
