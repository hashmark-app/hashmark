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

    /// An on-disk RTFD holds TXT.rtf and its attachments in one directory.
    /// Bound the combined size and read only regular files inside the package.
    static func convertRTFD(at url: URL, cancel: (() -> Bool)?) -> Result<ImportResult, ImportFailure> {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        do {
            let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            var children: [String: FileWrapper] = [:]
            var remaining = HTMLToMarkdown.maxImportBytes
            for file in files {
                if cancel?() == true { return .failure(.cancelled) }
                let values = try file.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
                guard let size = values.fileSize, size <= remaining else { return .failure(.tooLarge) }
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                guard data.count <= remaining else { return .failure(.tooLarge) }
                remaining -= data.count
                children[file.lastPathComponent] = FileWrapper(regularFileWithContents: data)
            }
            return convertRTFD(FileWrapper(directoryWithFileWrappers: children))
        } catch {
            return .failure(.corrupt)
        }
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
