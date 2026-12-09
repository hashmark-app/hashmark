import Foundation

public enum WebArchiveImporter {
    public static func convert(_ data: Data, sourceURL: URL? = nil) -> Result<ImportResult, ImportFailure> {
        guard data.count <= HTMLToMarkdown.maxImportBytes else { return .failure(.tooLarge) }

        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return .failure(.corrupt)
        }

        guard let mainResource = plist["WebMainResource"] as? [String: Any],
              let resourceData = mainResource["WebResourceData"] as? Data else {
            return .failure(.corrupt)
        }

        let mimeType = mainResource["WebResourceMIMEType"] as? String ?? ""
        guard mimeType.contains("html") || mimeType.contains("xml") || mimeType.isEmpty else {
            return .failure(.unsupported)
        }

        let encodingName = mainResource["WebResourceTextEncodingName"] as? String
        let archiveURL = (mainResource["WebResourceURL"] as? String).flatMap(URL.init(string:))
        let baseURL = sourceURL ?? archiveURL

        let html: String
        if let encodingName, let encoding = encodingFromName(encodingName) {
            guard let decoded = String(data: resourceData, encoding: encoding) else {
                return .failure(.corrupt)
            }
            html = decoded
        } else {
            html = HtmlFileImporter.decodeHTML(resourceData) ?? ""
        }

        guard !html.isEmpty else { return .failure(.empty) }

        var processed = html
        if let baseURL {
            processed = resolveRelativeLinks(processed, base: baseURL)
        }
        processed = HtmlFileImporter.stripHTMLMainContent(processed)

        return HTMLToMarkdown.convertForImport(processed)
            .map { ImportResult(markdown: $0) }
            .mapError { failure in
                switch failure {
                case .empty: return .empty
                case .inputTooLarge: return .tooLarge
                case .parseError: return .corrupt
                }
            }
    }

    private static func encodingFromName(_ name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8": return .utf8
        case "utf-16": return .utf16
        case "iso-8859-1", "latin1": return .isoLatin1
        case "windows-1252": return .windowsCP1252
        case "us-ascii": return .ascii
        case "shift_jis": return .shiftJIS
        case "euc-jp": return .japaneseEUC
        default:
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
        }
    }

    static func resolveRelativeLinks(_ html: String, base: URL) -> String {
        var result = html
        let patterns = [
            (#"href="([^"]*)"#, "href"),
            (#"src="([^"]*)"#, "src"),
        ]
        for (pattern, attr) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let nsHTML = result as NSString
            var replacements: [(NSRange, String)] = []
            regex.enumerateMatches(in: result, range: NSRange(location: 0, length: nsHTML.length)) { match, _, _ in
                guard let match, let valueRange = Range(match.range(at: 1), in: result) else { return }
                let value = String(result[valueRange])
                if value.hasPrefix("http://") || value.hasPrefix("https://") || value.hasPrefix("data:") || value.hasPrefix("#") { return }
                if let resolved = URL(string: value, relativeTo: base)?.absoluteString {
                    let full = "\(attr)=\"\(resolved)\""
                    replacements.append((match.range, full))
                }
            }
            for replacement in replacements.reversed() {
                let range = Range(replacement.0, in: result)!
                result.replaceSubrange(range, with: replacement.1)
            }
        }
        return result
    }
}
