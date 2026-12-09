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
        let bodySize = estimateBodyFontSize(pdf, samplePages: min(5, effectivePages))
        let repeatedLines = findRepeatedLines(pdf, pageCount: effectivePages)

        var pages: [String] = []
        var hadShortPage = false

        for i in 0..<effectivePages {
            progress?(i + 1, effectivePages)
            if cancel?() == true { return .failure(.cancelled) }

            guard let page = pdf.page(at: i) else { continue }
            let pageText = page.string ?? ""

            if pageText.trimmingCharacters(in: .whitespacesAndNewlines).count < minTextCharsForTextPage {
                hadShortPage = true
                var content = pageText.trimmingCharacters(in: .whitespacesAndNewlines)
                if mayContainImage(page) {
                    let result = autoreleasepool { OCRImporter.recognizePage(page, cancel: cancel) }
                    switch result {
                    case .success(let text): content = text
                    case .failure(.empty): break
                    case .failure(let error): return .failure(error)
                    }
                }
                if !content.isEmpty { pages.append(content) }
                continue
            }

            let processed = processPage(pageText, bodySize: bodySize, page: page, repeatedLines: repeatedLines)
            if !processed.isEmpty { pages.append(processed) }
        }

        let markdown = pages.joined(separator: "\n\n")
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

    private static func processPage(
        _ text: String,
        bodySize: CGFloat,
        page: PDFPage,
        repeatedLines: Set<String>
    ) -> String {
        var lines = text.components(separatedBy: .newlines)

        lines = lines.filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return true }
            if repeatedLines.contains(normalizeForComparison(trimmed)) { return false }
            if isPageNumber(trimmed) { return false }
            return true
        }

        lines = joinHyphenatedLines(lines)

        var result: [String] = []
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                result.append("")
                i += 1
                continue
            }

            if looksLikeListItem(trimmed) {
                result.append(trimmed)
                i += 1
                continue
            }

            result.append(trimmed)
            i += 1
        }

        return result.joined(separator: "\n")
    }

    private static func joinHyphenatedLines(_ lines: [String]) -> [String] {
        var result: [String] = []
        var i = 0
        while i < lines.count {
            var line = lines[i]
            if line.hasSuffix("-"), i + 1 < lines.count {
                let next = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if let first = next.first, first.isLowercase {
                    line = String(line.dropLast()) + next
                    i += 2
                    result.append(line)
                    continue
                }
            }
            result.append(line)
            i += 1
        }
        return result
    }

    private static func estimateBodyFontSize(_ pdf: PDFDocument, samplePages: Int) -> CGFloat {
        var sizeCounts: [CGFloat: Int] = [:]
        for i in 0..<samplePages {
            guard let page = pdf.page(at: i) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard let sel = page.selection(for: bounds) else { continue }
            guard let attrStr = sel.attributedString, attrStr.length > 0 else { continue }
            attrStr.enumerateAttribute(.font, in: NSRange(location: 0, length: attrStr.length)) { value, range, _ in
                if let font = value as? NSFont {
                    sizeCounts[font.pointSize, default: 0] += range.length
                }
            }
        }
        return sizeCounts.max { $0.value < $1.value }?.key ?? 12
    }

    private static func findRepeatedLines(_ pdf: PDFDocument, pageCount: Int) -> Set<String> {
        guard pageCount >= 4 else { return [] }
        var lineCounts: [String: Int] = [:]
        let sampled = min(pageCount, 20)
        for i in 0..<sampled {
            guard let page = pdf.page(at: i) else { continue }
            let text = page.string ?? ""
            let lines = text.components(separatedBy: .newlines)
            let candidates = Array(lines.prefix(3)) + Array(lines.suffix(3))
            for line in candidates {
                let norm = normalizeForComparison(line.trimmingCharacters(in: .whitespaces))
                guard !norm.isEmpty, norm.count < 200 else { continue }
                lineCounts[norm, default: 0] += 1
            }
        }
        let threshold = sampled / 2
        return Set(lineCounts.filter { $0.value >= threshold }.keys)
    }

    private static func normalizeForComparison(_ text: String) -> String {
        text.replacingOccurrences(of: "\\d+", with: "#", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func isPageNumber(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.range(of: #"^\d+$"#, options: .regularExpression) != nil { return true }
        if trimmed.range(of: #"^Page\s+\d+"#, options: [.regularExpression, .caseInsensitive]) != nil { return true }
        if trimmed.range(of: #"^-\s*\d+\s*-$"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func looksLikeListItem(_ text: String) -> Bool {
        text.range(of: #"^[•–\-]\s+"#, options: .regularExpression) != nil ||
        text.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) != nil
    }
}
