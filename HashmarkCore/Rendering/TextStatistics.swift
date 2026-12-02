import Foundation

/// Words, characters and reading time: the one rule shared by the status bar, `hashmark stats`
/// and the MCP `stats` tool.
public enum TextStatistics {
    public static let wordsPerMinute = 230

    /// Words as a reader sees them: markdown syntax (`#`, `*`, `-`, `|`…) isn't counted,
    /// and the targets of links and images aren't either.
    public static func countWords(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var visible = text
        if visible.contains("](") {
            visible = visible.replacingOccurrences(of: #"\]\([^)\s]*(\s+"[^"]*")?\)"#, with: "]", options: .regularExpression)
        }
        var count = 0
        let ns = visible as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, _, _, _ in
            count += 1
        }
        return count
    }

    /// Minutes at 230 words per minute, rounded up (0 for no words).
    public static func readingMinutes(words: Int) -> Int {
        words == 0 ? 0 : max(1, Int((Double(words) / Double(wordsPerMinute)).rounded(.up)))
    }

    public static func compute(_ text: String) -> (words: Int, characters: Int, readingMinutes: Int) {
        let words = countWords(text)
        return (words, text.count, readingMinutes(words: words))
    }
}
