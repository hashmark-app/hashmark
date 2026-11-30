import Foundation
import HashmarkCore

/// Word count and reading time for the status bar.
struct DocumentStatistics: Equatable {
    var words: Int
    var characters: Int
    /// Minutes at 230 words per minute, rounded up (0 for an empty document).
    var readingMinutes: Int

    static let wordsPerMinute = 230

    static func compute(_ text: String) -> DocumentStatistics {
        let words = countWords(text)
        let minutes = words == 0 ? 0 : max(1, Int((Double(words) / Double(wordsPerMinute)).rounded(.up)))
        return DocumentStatistics(words: words, characters: text.count, readingMinutes: minutes)
    }

    /// Words as a reader sees them: markdown syntax (`#`, `*`, `-`, `|`…) isn't counted,
    /// and the targets of links and images aren't either.
    static func countWords(_ text: String) -> Int {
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

    var summary: String { summary(goal: nil) }

    func summary(goal: Int?) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let n = formatter.string(from: NSNumber(value: words)) ?? String(words)
        var wordText = words == 1 ? "1 word" : "\(n) words"
        if let goal, goal > 0 {
            let total = formatter.string(from: NSNumber(value: goal)) ?? String(goal)
            let percent = min(999, words * 100 / goal)
            wordText = "\(n) / \(total) words (\(percent)%\(words >= goal ? " ✓" : ""))"
        }
        guard readingMinutes > 0 else { return wordText }
        return "\(wordText) · \(readingMinutes) min read"
    }
}
