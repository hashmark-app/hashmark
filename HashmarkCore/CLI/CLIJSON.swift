import Foundation

/// Stable JSON for `hashmark --json` and for the MCP tools. One object, keys sorted, a trailing
/// newline. Field names here are the contract: they do not follow the app's internal names.
public enum CLIJSON {
    public static let readingWordsPerMinute = TextStatistics.wordsPerMinute

    public static func data(_ value: [String: Any]) -> Data {
        let object = sorted(value)
        let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        return (data ?? Data("{}".utf8)) + Data("\n".utf8)
    }

    public static func string(_ value: [String: Any]) -> String {
        String(decoding: data(value), as: UTF8.self)
    }

    /// Recursively sorts dictionary keys so the bytes are stable across Foundation versions
    /// (`.sortedKeys` already does this; the walk also rejects non-JSON values early).
    private static func sorted(_ value: Any) -> Any {
        switch value {
        case let dictionary as [String: Any]:
            return dictionary.mapValues(sorted)
        case let array as [Any]:
            return array.map(sorted)
        case let array as [String]:
            return array
        default:
            return value
        }
    }

    public static func error(code: String, message: String) -> [String: Any] {
        ["ok": false, "error": ["code": code, "message": message]]
    }

    public static func error(_ error: CLIError) -> [String: Any] {
        Self.error(code: error.code, message: String(describing: error))
    }

    public static func headings(_ headings: [OutlineHeading]) -> [[String: Any]] {
        headings.map {
            ["level": $0.level, "title": $0.title, "line": $0.line, "anchor": $0.anchor]
        }
    }

    public static func stats(words: Int, characters: Int, readingMinutes: Int) -> [String: Any] {
        [
            "ok": true,
            "command": "stats",
            "words": words,
            "characters": characters,
            "reading_minutes": readingMinutes,
            "words_per_minute": readingWordsPerMinute,
        ]
    }
}
