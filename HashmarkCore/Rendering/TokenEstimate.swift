import Foundation

public struct TokenEstimate: Equatable, Sendable {
    public let characters: Int
    public let approximateTokens: Int

    public init(_ text: String) {
        characters = max(0, text.count)
        approximateTokens = max(0, Self.roundToTwoSignificantFigures(Self.estimateTokens(text)))
    }

    private static func estimateTokens(_ text: String) -> Int {
        var tokens: Double = 0
        var inCodeFence = false
        var inTable = false

        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCodeFence.toggle()
                tokens += Double(line.count) / 3.5
                continue
            }
            if !inCodeFence, trimmed.range(of: #"^\|.*\|"#, options: .regularExpression) != nil {
                inTable = true
            } else if inTable, !trimmed.isEmpty {
                inTable = false
            }

            let useCodeRate = inCodeFence || inTable
            for char in line {
                if isCJK(char) {
                    tokens += 1.3
                } else if useCodeRate {
                    tokens += 1.0 / 3.5
                } else {
                    tokens += 1.0 / 4.0
                }
            }
            tokens += 1.0 / 4.0
        }
        return Int(tokens.rounded())
    }

    private static func isCJK(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x4E00...0x9FFF).contains(v) ||
               (0x3400...0x4DBF).contains(v) ||
               (0x20000...0x2A6DF).contains(v) ||
               (0x2A700...0x2B73F).contains(v) ||
               (0x2B740...0x2B81F).contains(v) ||
               (0x2B820...0x2CEAF).contains(v) ||
               (0xF900...0xFAFF).contains(v) ||
               (0x3040...0x309F).contains(v) ||
               (0x30A0...0x30FF).contains(v) ||
               (0xAC00...0xD7AF).contains(v) ||
               (0x1100...0x11FF).contains(v) ||
               (0x3130...0x318F).contains(v)
    }

    static func roundToTwoSignificantFigures(_ value: Int) -> Int {
        guard value >= 10 else { return value }
        let digits = Int(log10(Double(value)))
        let factor = Int(pow(10.0, Double(digits - 1)))
        return ((value + factor / 2) / factor) * factor
    }
}
