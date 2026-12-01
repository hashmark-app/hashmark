import Foundation

/// How a file's text is stored: its encoding and the byte-order mark it began with, so a save
/// writes the file back the way it came (an unchanged file, byte for byte).
public struct TextFileFormat: Equatable {
    public let encoding: String.Encoding
    /// The byte-order mark the file began with (empty if none).
    public let bom: Data

    public init(encoding: String.Encoding, bom: Data = Data()) {
        self.encoding = encoding
        self.bom = bom
    }

    public static let utf8 = TextFileFormat(encoding: .utf8)

    /// Whether `text` can be saved in this format without losing characters.
    public func canEncode(_ text: String) -> Bool {
        encoding == .utf8 || text.canBeConverted(to: encoding)
    }

    /// `text` in this format, or nil if it has characters the encoding can't hold.
    public func encode(_ text: String) -> Data? {
        guard let body = encoding == .utf8 ? Data(text.utf8) : text.data(using: encoding, allowLossyConversion: false) else { return nil }
        return bom.isEmpty ? body : bom + body
    }

    /// A one-byte-per-character encoding (Latin 1, Windows Latin 1, Mac Roman…): one of these can't
    /// always be told from another by the bytes alone.
    public var isSingleByte: Bool {
        [.isoLatin1, .isoLatin2, .macOSRoman, .windowsCP1250, .windowsCP1251, .windowsCP1252,
         .windowsCP1253, .windowsCP1254].contains(encoding)
    }

    /// The encoding's name as people know it ("Western (ISO Latin 1)", "Unicode (UTF-16)"…).
    public var name: String { String.localizedName(of: encoding) }
}

/// Decodes a markdown file: UTF-8 (with or without BOM), UTF-16 with a BOM, else a detected
/// encoding (Windows Latin 1, Mac Roman, ISO Latin 1, UTF-16 without a BOM).
public enum TextDecoding {
    public static func decode(_ data: Data) throws -> String {
        try decodeFile(data).text
    }

    /// Prefer the previous legacy encoding for ambiguous bytes on reload. Plain ASCII in
    /// particular occurs in every supported single-byte encoding.
    public static func decodeFile(_ data: Data, preferring known: TextFileFormat? = nil) throws -> (text: String, format: TextFileFormat) {
        let prefix = data.prefix(3)
        for (mark, encoding): ([UInt8], String.Encoding) in [
            ([0xEF, 0xBB, 0xBF], .utf8), ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)
        ] where prefix.starts(with: mark) {
            let body = data.dropFirst(mark.count)
            // Foundation silently discards a trailing partial UTF-16 code unit.
            guard encoding == .utf8 || body.count.isMultiple(of: 2) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            // Everything after the BOM is content, a second U+FEFF included. Foundation strips a
            // leading UTF-8 BOM on macOS but keeps it on iOS: decode what follows the mark, and
            // put back a U+FEFF that Foundation took away.
            guard var text = String(data: body, encoding: encoding) else {
                throw CocoaError(.fileReadInapplicableStringEncoding)
            }
            if encoding == .utf8, body.starts(with: mark), text.unicodeScalars.first != "\u{FEFF}" {
                text = "\u{FEFF}" + text
            }
            return (text, TextFileFormat(encoding: encoding, bom: Data(mark)))
        }

        // ASCII Markdown syntax in BOM-less UTF-16 contains NUL bytes, even when the
        // same bytes are technically valid UTF-8. Check the byte lanes before UTF-8.
        let sample = data.prefix(128)
        if data.count.isMultiple(of: 2), sample.contains(0) {
            var evenZeros = 0, oddZeros = 0
            for (offset, byte) in sample.enumerated() where byte == 0 {
                if offset.isMultiple(of: 2) { evenZeros += 1 } else { oddZeros += 1 }
            }
            if evenZeros != oddZeros, max(evenZeros, oddZeros) * 8 >= sample.count {
                let encoding: String.Encoding = oddZeros > evenZeros ? .utf16LittleEndian : .utf16BigEndian
                if let text = String(data: data, encoding: encoding) {
                    return (text, TextFileFormat(encoding: encoding))
                }
            }
        }

        if let text = String(data: data, encoding: .utf8) {
            if let known, known.isSingleByte, text.utf8.allSatisfy({ $0 < 128 }) { return (text, known) }
            return (text, .utf8)
        }
        if let known, known.isSingleByte, let text = String(data: data, encoding: known.encoding) {
            return (text, known)
        }

        var converted: NSString?
        var lossy: ObjCBool = false
        let raw = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: [String.Encoding.utf16.rawValue, String.Encoding.windowsCP1252.rawValue,
                                         String.Encoding.macOSRoman.rawValue, String.Encoding.isoLatin1.rawValue],
                .allowLossyKey: false,
            ],
            convertedString: &converted,
            usedLossyConversion: &lossy)
        guard raw != 0, !lossy.boolValue, let converted else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        var encoding = String.Encoding(rawValue: raw)
        if encoding == .utf16 {
            encoding = (converted as String).data(using: .utf16BigEndian) == data ? .utf16BigEndian : .utf16LittleEndian
        }
        // Foundation can guess a different Western code page from the same bytes.
        // Prefer Windows-1252 when its printable punctuation distinguishes it from Latin-1.
        if [.isoLatin1, .isoLatin2, .windowsCP1250, .windowsCP1252].contains(encoding),
           data.contains(where: { (0x80...0x9F).contains($0) }),
           let western = String(data: data, encoding: .windowsCP1252) {
            return (western, TextFileFormat(encoding: .windowsCP1252))
        }
        let format = TextFileFormat(encoding: encoding)
        guard format.encode(converted as String) == data else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return (converted as String, format)
    }
}
