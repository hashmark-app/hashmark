import AppKit
import PDFKit

public enum PDFImporter {
    public static let maxPages = 2_000
    public static let minTextCharsForTextPage = 20

    public typealias ProgressCallback = (Int, Int) -> Void

    public static func convert(
        data: Data,
        password: String? = nil,
        progress: ProgressCallback? = nil,
        cancel: (() -> Bool)? = nil
    ) -> Result<ImportResult, ImportFailure> {
        guard let pdf = PDFDocument(data: data) else { return .failure(.corrupt) }
        if pdf.isLocked, password.map({ pdf.unlock(withPassword: $0) }) != true { return .failure(.locked) }

        let pageCount = pdf.pageCount
        guard pageCount > 0 else { return .failure(.empty) }

        let effectivePages = min(pageCount, maxPages)

        // Pass 1: each page's lines (with where they sit and their font), or its recognised text.
        enum Page { case lines([PDFLine], height: CGFloat), raw(String) }
        var content: [Page] = []
        var hadShortPage = false

        for i in 0..<effectivePages {
            progress?(i + 1, effectivePages)
            if cancel?() == true { return .failure(.cancelled) }

            guard let page = pdf.page(at: i) else { continue }
            let pageText = page.string ?? ""

            if pageText.trimmingCharacters(in: .whitespacesAndNewlines).count < minTextCharsForTextPage {
                hadShortPage = true
                var text = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
                if mayContainImage(page) {
                    let result = autoreleasepool { OCRImporter.recognizePage(page, cancel: cancel) }
                    switch result {
                    case .success(let recognised): text = recognised
                    case .failure(.empty): break
                    case .failure(let error): return .failure(error)
                    }
                }
                if !text.isEmpty { content.append(.raw(text)) }
                continue
            }
            let height = page.bounds(for: .mediaBox).height
            content.append(.lines(autoreleasepool { lines(of: page) }, height: height))
        }

        // Pass 2: what is body text, which sizes are headings, what repeats on every page.
        let textPages: [[PDFLine]] = content.compactMap { if case .lines(let l, _) = $0 { return l } else { return nil } }
        let height = content.lazy.compactMap { if case .lines(_, let h) = $0 { return h } else { return nil } }.first ?? 792
        let body = PDFStructure.bodySize(of: textPages)
        var context = PDFStructure.Context(
            bodySize: body,
            headingSizes: PDFStructure.headingSizes(of: textPages, bodySize: body),
            pageHeight: height,
            repeated: PDFStructure.repeatedLines(in: textPages, pageHeight: height))

        var blocks: [PDFStructure.Block] = []
        for page in content {
            switch page {
            case .raw(let text): blocks.append(.raw(text))
            case .lines(let lines, let pageHeight):
                context.pageHeight = pageHeight
                PDFStructure.append(PDFStructure.blocks(for: lines, context: context), to: &blocks)
            }
        }
        let markdown = PDFStructure.markdown(blocks)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !markdown.isEmpty || hadShortPage else { return .failure(.empty) }

        var notes: [ImportResult.Note] = []
        if markdown.isEmpty { notes.append(.noTextRecognized) }
        if effectivePages < pageCount { notes.append(.truncatedAtPage(effectivePages)) }

        return .success(ImportResult(
            markdown: markdown,
            notes: notes
        ))
    }

    public static func ocrPageIndices(
        data: Data,
        cancel: (() -> Bool)? = nil
    ) -> [Int] {
        guard let pdf = PDFDocument(data: data), !pdf.isLocked else { return [] }
        let effectivePages = min(pdf.pageCount, maxPages)
        var indices: [Int] = []
        for i in 0..<effectivePages {
            if cancel?() == true { break }
            guard let page = pdf.page(at: i) else { continue }
            let text = page.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).count < minTextCharsForTextPage, mayContainImage(page) {
                indices.append(i)
            }
        }
        return indices
    }

    /// Image data can be inline (BI) or painted from an external object (Do),
    /// including a form containing an image. Text-only pages need neither.
    private static func mayContainImage(_ page: PDFPage) -> Bool {
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return true }
        defer { CGPDFOperatorTableRelease(table) }
        let stream = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(stream) }
        let mark: CGPDFOperatorCallback = { _, info in
            info?.assumingMemoryBound(to: Bool.self).pointee = true
        }
        CGPDFOperatorTableSetCallback(table, "BI", mark)
        CGPDFOperatorTableSetCallback(table, "Do", mark)
        var found = false
        let scanned = withUnsafeMutablePointer(to: &found) { flag in
            let scanner = CGPDFScannerCreate(stream, table, flag)
            defer { CGPDFScannerRelease(scanner) }
            return CGPDFScannerScan(scanner)
        }
        return !scanned || found
    }

    /// A page's lines in reading order, each with its position and the font most of it is set in.
    /// A page PDFKit can't split into lines gives one line per newline of its text, spaced
    /// apart so each stays its own paragraph.
    private static func lines(of page: PDFPage) -> [PDFLine] {
        let bounds = page.bounds(for: .mediaBox)
        var result: [PDFLine] = []
        if let selection = page.selection(for: bounds) {
            for line in selection.selectionsByLine() {
                // PDFKit puts a carriage return where a line's text jumps (a page number at the
                // right edge of a contents entry, say); it is a space in running text.
                guard let text = line.string?.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\r", with: " ")
                    .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\u{2028}", with: " ").replacingOccurrences(of: "\u{2029}", with: " ")
                    .replacingOccurrences(of: "\u{FFFC}", with: "") // an inline image or a drawn rule
                    .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
                let rect = line.bounds(for: page)
                var sizes: [CGFloat: Int] = [:]
                var bold = 0
                var total = 0
                if let attributed = line.attributedString {
                    let string = attributed.string as NSString
                    attributed.enumerateAttribute(.font, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
                        guard let font = value as? NSFont else { return }
                        let letters = string.substring(with: range).filter { !$0.isWhitespace }.count
                        guard letters > 0 else { return }
                        sizes[(font.pointSize * 2).rounded() / 2, default: 0] += letters
                        total += letters
                        if isBold(font) { bold += letters }
                    }
                }
                let size = sizes.max { $0.value != $1.value ? $0.value < $1.value : $0.key < $1.key }?.key ?? max(rect.height * 0.8, 1)
                result.append(PDFLine(text, x: rect.minX, maxX: rect.maxX, y: rect.minY, size: size,
                                      bold: total > 0 && Double(bold) / Double(total) >= 0.9))
            }
        }
        if !result.isEmpty { return PDFStructure.joiningPiecesOnOneLine(result) }
        let size: CGFloat = 12
        return (page.string ?? "").components(separatedBy: .newlines).enumerated().map { index, text in
            PDFLine(text, x: 72, y: bounds.height - 72 - CGFloat(index) * size * 3, size: size)
        }
    }

    private static func isBold(_ font: NSFont) -> Bool {
        if font.fontDescriptor.symbolicTraits.contains(.bold) { return true }
        let name = font.fontName.lowercased()
        return ["bold", "black", "heavy", "semibold", "demi"].contains { name.contains($0) }
    }
}
