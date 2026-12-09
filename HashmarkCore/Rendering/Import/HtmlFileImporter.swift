import Foundation
import SwiftSoup

public enum HtmlFileImporter {
    public static func convert(_ data: Data) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        guard let html = decodeHTML(data), !html.isEmpty else { return .failure(.corrupt) }

        return convertHTML(html)
    }

    /// Select the saved page's main content before converting it. Work on the parsed
    /// tree so comments, script strings and malformed end tags cannot set the bounds.
    static func convertHTML(_ html: String, baseURL: URL? = nil) -> Result<ImportResult, ImportFailure> {
        guard html.utf8.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }
        do {
            let document = try SwiftSoup.parse(html, baseURL?.absoluteString ?? "")
            guard let body = document.body() else { return .failure(.empty) }
            let content = try body.select("main").first() ?? body.select("article").first() ?? body
            let images = try content.select("img")
            let imageCount = images.size()
            try images.remove()
            if baseURL != nil {
                for link in try content.select("a[href]") {
                    let href = try link.attr("href")
                    if !href.hasPrefix("#"), let resolved = URL(string: href, relativeTo: baseURL) {
                        try link.attr("href", resolved.absoluteString)
                    }
                }
            }
            guard let markdown = HTMLToMarkdown.convertBody(content) else { return .failure(.empty) }
            return .success(ImportResult(markdown: markdown, notes: imageCount > 0 ? [.skippedImages(imageCount)] : []))
        } catch {
            return .failure(.corrupt)
        }
    }

    static func decodeHTML(_ data: Data) -> String? {
        if let charset = detectCharset(data), let encoding = encoding(for: charset),
           let text = String(data: data, encoding: encoding) { return text }
        return try? TextDecoding.decode(data)
    }

    private static func detectCharset(_ data: Data) -> String? {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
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
}
