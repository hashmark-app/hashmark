import Foundation

public enum MarkdownSniffer {
    public static func looksLikeMarkdown(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        var signals = 0
        var hasFence = false
        var hasTableDelimiter = false

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
        var consecutiveListItems = 0
        var maxConsecutiveListItems = 0
        var hasListRun = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.range(of: #"^#{1,6}\s+\S"#, options: .regularExpression) != nil {
                signals += 1
            }

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                hasFence = true
            }

            if trimmed.range(of: #"^\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$"#, options: .regularExpression) != nil {
                hasTableDelimiter = true
            }

            if trimmed.range(of: #"^[-*+]\s+\S"#, options: .regularExpression) != nil ||
               trimmed.range(of: #"^\d+[.)]\s+\S"#, options: .regularExpression) != nil {
                consecutiveListItems += 1
                maxConsecutiveListItems = max(maxConsecutiveListItems, consecutiveListItems)
            } else if !trimmed.isEmpty {
                consecutiveListItems = 0
            }

            if trimmed.range(of: #"^>\s"#, options: .regularExpression) != nil {
                signals += 1
            }
        }

        if maxConsecutiveListItems >= 2 { hasListRun = true; signals += 1 }

        if hasFence { return true }
        if hasTableDelimiter { return true }

        if text.range(of: #"\*\*[^\s*].*?\*\*"#, options: .regularExpression) != nil { signals += 1 }
        if text.range(of: #"`[^`]+`"#, options: .regularExpression) != nil { signals += 1 }
        if text.range(of: #"\[[^\]]+\]\(https?://[^\)]+\)"#, options: .regularExpression) != nil { signals += 1 }

        return signals >= 2
    }

    public static func htmlHasStructuralElements(_ html: String) -> Bool {
        let lower = html.lowercased()
        let structuralPatterns = ["<table", "<pre", "<code", "<img"]
        return structuralPatterns.contains { lower.contains($0) }
    }
}
