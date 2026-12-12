import Foundation

/// Synchronous entry point for a background import. Progress counts PDF pages or EPUB chapters.
public enum Importer {
    public typealias ProgressCallback = (Int, Int) -> Void

    public static func importFile(
        at url: URL,
        password: String? = nil,
        progress: ProgressCallback? = nil,
        cancel: (() -> Bool)? = nil
    ) -> Result<ImportResult, ImportFailure> {
        if cancel?() == true { return .failure(.cancelled) }
        guard url.isFileURL else { return .failure(.unsupported) }
        if ImportKind.isPages(url) { return .failure(.pagesUnsupported) }
        guard let kind = ImportKind.kind(of: url) else { return .failure(.unsupported) }

        do {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .fileSizeKey])
            if kind == .rtfd, values.isDirectory == true {
                let result = RtfImporter.convertRTFD(at: url, cancel: cancel)
                return cancel?() == true ? .failure(.cancelled) : result
            }
            guard values.isRegularFile == true else { return .failure(.corrupt) }
            switch kind {
            case .html, .webArchive, .doc, .rtf, .rtfd:
                if let size = values.fileSize, size > HTMLToMarkdown.maxImportBytes { return .failure(.tooLarge) }
            case .pdf, .docx, .epub, .image:
                break
            }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard !data.isEmpty else { return .failure(.empty) }

            let result: Result<ImportResult, ImportFailure>
            switch kind {
            case .pdf: result = PDFImporter.convert(data: data, password: password, progress: progress, cancel: cancel)
            case .docx: result = DocxImporter.convert(data)
            case .doc: result = DocImporter.convert(data)
            case .epub: result = EpubImporter.convert(data, progress: progress, cancel: cancel)
            case .rtf: result = RtfImporter.convert(data)
            case .rtfd: result = RtfImporter.convertRTFDData(data)
            case .html: result = HtmlFileImporter.convert(data)
            case .webArchive: result = WebArchiveImporter.convert(data, sourceURL: url)
            case .image: result = OCRImporter.convert(data, cancel: cancel)
            }
            return cancel?() == true ? .failure(.cancelled) : result
        } catch {
            return .failure(.corrupt)
        }
    }
}
