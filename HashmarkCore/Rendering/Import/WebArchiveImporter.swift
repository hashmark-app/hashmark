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
        let baseURL = archiveURL ?? sourceURL

        let declaredText = encodingName.flatMap(encodingFromName).flatMap { String(data: resourceData, encoding: $0) }
        guard let html = declaredText ?? HtmlFileImporter.decodeHTML(resourceData) else { return .failure(.corrupt) }
        return HtmlFileImporter.convertHTML(html, baseURL: baseURL)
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
}
