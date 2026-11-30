import Foundation

/// GitHub emoji shortcodes (`:rocket:` → 🚀), from github/gemoji.
public enum Emoji {
    public static let table: [String: String] = {
        guard let url = ScriptEngine.resourceBundle.url(forResource: "emoji", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }()

    private static let pattern = try! NSRegularExpression(pattern: #":([a-z0-9_+\-]{1,60}):"#)

    /// Replaces known shortcodes; unknown ones (and things like `10:30:00`) are left alone.
    public static func replaceShortcodes(in text: String) -> String {
        guard text.contains(":") else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let emoji = table[ns.substring(with: match.range(at: 1))] else { continue }
            guard match.range.location >= last else { continue }
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            result += emoji
            last = NSMaxRange(match.range)
        }
        guard last > 0 else { return text }
        result += ns.substring(from: last)
        return result
    }
}
