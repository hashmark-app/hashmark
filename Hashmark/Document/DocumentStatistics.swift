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
        // A reading time of a day or more isn't useful at a glance: the status bar shows only
        // the word count then (the tooltip has the full value).
        guard readingMinutes > 0, readingMinutes < Self.minutesPerDay,
              let time = Self.readingTimeText(minutes: readingMinutes) else { return wordText }
        return "\(wordText) · \(time) read"
    }

    /// The status bar's tooltip: the full counts, including a reading time of any length.
    func detail(locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        let w = formatter.string(from: NSNumber(value: words)) ?? String(words)
        let c = formatter.string(from: NSNumber(value: characters)) ?? String(characters)
        var text = "\(words == 1 ? "1 word" : "\(w) words"), \(characters == 1 ? "1 character" : "\(c) characters")"
        if let time = Self.readingTimeText(minutes: readingMinutes, locale: locale) {
            text += "\nReading time: \(time) (at \(Self.wordsPerMinute) words a minute)"
        }
        return text
    }

    static let minutesPerDay = 24 * 60

    /// Reading time as people say it, localized: minutes under an hour ("12 min"), hours and
    /// minutes under a day ("1 hr, 40 min", "3 hr"), then days and hours to the nearest hour
    /// ("4 days, 6 hr"). Nil for no reading time.
    static func readingTimeText(minutes: Int, locale: Locale = .current) -> String? {
        guard minutes > 0 else { return nil }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .short
        formatter.zeroFormattingBehavior = .dropAll
        if minutes < minutesPerDay {
            formatter.allowedUnits = [.hour, .minute]
            return formatter.string(from: TimeInterval(minutes * 60))
        }
        formatter.allowedUnits = [.day, .hour]
        let hours = (minutes + 30) / 60
        return formatter.string(from: TimeInterval(hours * 3600))
    }
}
