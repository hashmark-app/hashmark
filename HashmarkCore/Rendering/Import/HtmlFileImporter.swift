import Foundation

public enum HtmlFileImporter {
    public static func convert(_ data: Data) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        guard let html = decodeHTML(data), !html.isEmpty else { return .failure(.corrupt) }

        let processed = stripHTMLMainContent(html)
        return HTMLToMarkdown.convertForImport(processed)
            .map { ImportResult(markdown: $0, notes: imageNotes(html)) }
            .mapError { failure in
                switch failure {
                case .empty: return .empty
                case .inputTooLarge: return .tooLarge
                case .parseError: return .corrupt
                }
            }
    }

    static func decodeHTML(_ data: Data) -> String? {
        if let charset = detectCharset(data), let encoding = encoding(for: charset) {
            return String(data: data, encoding: encoding)
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let latin1 = String(data: data, encoding: .windowsCP1252) { return latin1 }
        return nil
    }

    private static func detectCharset(_ data: Data) -> String? {
        guard let head = String(data: data.prefix(2048), encoding: .ascii) else { return nil }
        let lower = head.lowercased()

        if let range = lower.range(of: "charset=") {
            var rest = lower[range.upperBound...]
            if rest.first == "\"" || rest.first == "'" { rest = rest.dropFirst() }
            let end = rest.firstIndex { $0 == "\"" || $0 == "'" || $0 == ";" || $0 == " " || $0 == ">" } ?? rest.endIndex
            let charset = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            if !charset.isEmpty { return charset }
        }
        return nil
    }

    private static func encoding(for charset: String) -> String.Encoding? {
        switch charset.lowercased() {
        case "utf-8": return .utf8
        case "utf-16": return .utf16
        case "iso-8859-1", "latin1", "latin-1": return .isoLatin1
        case "windows-1252", "cp1252": return .windowsCP1252
        case "us-ascii", "ascii": return .ascii
        case "shift_jis", "shift-jis": return .shiftJIS
        case "euc-jp": return .japaneseEUC
        case "euc-kr": return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        case "iso-8859-2", "latin2": return .isoLatin2
        case "gb2312", "gbk", "gb18030": return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        default: return nil
        }
    }

    static func stripHTMLMainContent(_ html: String) -> String {
        let lower = html.lowercased()
        if let mainStart = lower.range(of: "<main"),
           let mainEnd = lower.range(of: "</main>") {
            let startContent = html[mainStart.lowerBound..<mainEnd.upperBound]
            return String(startContent)
        }
        if let articleStart = lower.range(of: "<article"),
           let articleEnd = lower.range(of: "</article>") {
            let startContent = html[articleStart.lowerBound..<articleEnd.upperBound]
            return String(startContent)
        }
        return html
    }

    private static func imageNotes(_ html: String) -> [ImportResult.Note] {
        let lower = html.lowercased()
        var count = 0
        var searchRange = lower.startIndex..<lower.endIndex
        while let range = lower.range(of: "<img", range: searchRange) {
            count += 1
            searchRange = range.upperBound..<lower.endIndex
        }
        return count > 0 ? [.skippedImages(count)] : []
    }
}
