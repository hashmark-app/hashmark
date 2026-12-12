import Foundation

public enum MarkdownSniffer {
    /// True for a fence, a table delimiter row, or two or more *different* signal kinds.
    /// Repeating one kind (two headings, two quotes) is still a single signal.
    public static func looksLikeMarkdown(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        var kinds: Set<Signal> = []
        var hasFence = false
        var hasTableDelimiter = false

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        var consecutiveListItems = 0
        var maxConsecutiveListItems = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.range(of: #"^#{1,6}\s+\S"#, options: .regularExpression) != nil {
                kinds.insert(.heading)
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                hasFence = true
            }

            if Self.isTableDelimiter(trimmed) { hasTableDelimiter = true }

            if trimmed.range(of: #"^[-*+]\s+\S"#, options: .regularExpression) != nil ||
               trimmed.range(of: #"^\d+[.)]\s+\S"#, options: .regularExpression) != nil {
                consecutiveListItems += 1
                maxConsecutiveListItems = max(maxConsecutiveListItems, consecutiveListItems)
            } else if !trimmed.isEmpty {
                consecutiveListItems = 0
            }

            if trimmed.range(of: #"^>\s"#, options: .regularExpression) != nil {
                kinds.insert(.quote)
            }
        }

        if hasFence || hasTableDelimiter { return true }

        if maxConsecutiveListItems >= 2 { kinds.insert(.listRun) }
        if text.range(of: #"\*\*[^\s*].*?\*\*"#, options: .regularExpression) != nil { kinds.insert(.bold) }
        if text.range(of: #"`[^`]+`"#, options: .regularExpression) != nil { kinds.insert(.inlineCode) }
        if text.range(of: #"\[[^\]]+\]\(https?://[^\)]+\)"#, options: .regularExpression) != nil { kinds.insert(.link) }

        return kinds.count >= 2
    }

    /// Structural HTML the plain text may have dropped: a table, a code block, or an image.
    /// Inline `<code>` is not structural (spec 5.2).
    public static func htmlHasStructuralElements(_ html: String) -> Bool {
        htmlContainsTag(html, "table") || htmlContainsTag(html, "pre") || htmlContainsTag(html, "img")
    }

    /// True when `html` has a `<table>`, `<pre>`, or `<img>` that `plain` does not already show.
    /// Each tag is checked against its own plain-text marker, so a pipe does not excuse a missing image.
    public static func htmlHasStructureMissingFromPlainText(_ html: String, _ plain: String) -> Bool {
        if htmlContainsTag(html, "table"), !plainTextHasTableDelimiter(plain) { return true }
        if htmlContainsTag(html, "pre"), !plainTextHasFence(plain) { return true }
        if htmlContainsTag(html, "img"), !plain.contains("![") { return true }
        return false
    }

    private enum Signal { case heading, quote, listRun, bold, inlineCode, link }

    /// A real tag, not a mention inside text (`<table` in a sentence, `<img` in `<imgx`).
    static func htmlContainsTag(_ html: String, _ tag: String) -> Bool {
        let lower = html.lowercased()
        let needle = "<" + tag
        var search = lower.startIndex
        while let range = lower.range(of: needle, range: search..<lower.endIndex) {
            let after = range.upperBound
            if after == lower.endIndex || !lower[after].isLetter && lower[after] != "-" {
                return true
            }
            search = after
        }
        return false
    }

    static func plainTextHasFence(_ plain: String) -> Bool {
        plain.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~")
        }
    }

    static func plainTextHasTableDelimiter(_ plain: String) -> Bool {
        plain.split(separator: "\n", omittingEmptySubsequences: false).contains { line in
            isTableDelimiter(line.trimmingCharacters(in: .whitespaces))
        }
    }

    /// A GFM delimiter row, including a one-column `| --- |`. A bare `---` is a rule, not a table.
    private static func isTableDelimiter(_ trimmed: String) -> Bool {
        guard trimmed.contains("|") else { return false }
        return trimmed.range(of: #"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)*\|?\s*$"#, options: .regularExpression) != nil
    }
}
