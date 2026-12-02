import Foundation
import HashmarkCore

/// Word count and reading time for the status bar.
struct DocumentStatistics: Equatable {
    var words: Int
    var characters: Int
    /// Minutes at 230 words per minute, rounded up (0 for an empty document).
    var readingMinutes: Int

    static let wordsPerMinute = TextStatistics.wordsPerMinute

    static func compute(_ text: String) -> DocumentStatistics {
        let counted = TextStatistics.compute(text)
        return DocumentStatistics(words: counted.words, characters: counted.characters, readingMinutes: counted.readingMinutes)
    }

    /// Words as a reader sees them (`TextStatistics`, shared with `hashmark stats`).
    static func countWords(_ text: String) -> Int { TextStatistics.countWords(text) }

    var summary: String { summary(goal: nil) }

    func summary(goal: Int?) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let n = formatter.string(from: NSNumber(value: words)) ?? String(words)
        var wordText = Self.count(words, one: "1 word", other: "%@ words")
        if let goal, goal > 0 {
            let total = formatter.string(from: NSNumber(value: goal)) ?? String(goal)
            let percent = min(999, words * 100 / goal)
            wordText = words >= goal
                ? L10n.format("%1$@ / %2$@ words (%3$lld%% ✓)", n, total, percent)
                : L10n.format("%1$@ / %2$@ words (%3$lld%%)", n, total, percent)
        }
        // A reading time of a day or more isn't useful at a glance: the status bar shows only
        // the word count then (the tooltip has the full value).
        guard readingMinutes > 0, readingMinutes < Self.minutesPerDay,
              let time = Self.readingTimeText(minutes: readingMinutes) else { return wordText }
        return L10n.format("%@ · %@ read", wordText, time)
    }

    /// The status bar's tooltip: the full counts, including a reading time of any length.
    func detail(locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        let w = formatter.string(from: NSNumber(value: words)) ?? String(words)
        let c = formatter.string(from: NSNumber(value: characters)) ?? String(characters)
        let wordText = Self.count(words, one: "1 word", other: "%@ words")
        let characterText = Self.count(characters, one: "1 character", other: "%@ characters")
        var text = L10n.format("%1$@, %2$@", wordText, characterText)
        if let time = Self.readingTimeText(minutes: readingMinutes, locale: locale) {
            text += "\n" + L10n.format("Reading time: %@ (at %lld words a minute)", time, Self.wordsPerMinute)
        }
        return text
    }

    static let minutesPerDay = 24 * 60

    /// A count with the catalog's singular and plural. The number is grouped for the locale.
    static func count(_ value: Int, one: String.LocalizationValue, other: String.LocalizationValue) -> String {
        if value == 1 { return L10n.text(one) }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let grouped = formatter.string(from: NSNumber(value: value)) ?? String(value)
        return L10n.format(other, grouped)
    }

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
