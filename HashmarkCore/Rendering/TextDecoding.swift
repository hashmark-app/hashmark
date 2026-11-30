import Foundation

/// Decodes a markdown file: UTF-8 (with or without BOM), else a detected encoding.
public enum TextDecoding {
    public static func decode(_ data: Data) throws -> String {
        if var string = String(data: data, encoding: .utf8) {
            if string.hasPrefix("\u{FEFF}") { string.removeFirst() }
            return string
        }
        var converted: NSString?
        var lossy: ObjCBool = false
        let encoding = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: [String.Encoding.utf16.rawValue, String.Encoding.windowsCP1252.rawValue,
                                         String.Encoding.macOSRoman.rawValue, String.Encoding.isoLatin1.rawValue],
                .allowLossyKey: false,
            ],
            convertedString: &converted,
            usedLossyConversion: &lossy)
        if encoding != 0, let converted {
            return converted as String
        }
        throw CocoaError(.fileReadInapplicableStringEncoding)
    }
}
