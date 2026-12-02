import Foundation

/// User-facing copy. Every string here is a catalog key in `Localizable.xcstrings`.
/// Command-line output and JSON keys are not localized.
enum L10n {
    /// UI tests set this so every catalog string is drawn twice as long.
    static var pseudoLocale: Bool {
        ProcessInfo.processInfo.environment["HASHMARK_PSEUDO_LOCALE"] == "1"
    }

    static func text(_ key: String.LocalizationValue) -> String {
        widen(String(localized: key))
    }

    static func format(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        widen(String(format: String(localized: key), locale: .current, arguments: arguments))
    }

    /// For positions (line and column numbers): the numbers are never grouped. The current
    /// locale would write line 1234 as "1,234", which in "Ln 1,234, Col 5" reads as two numbers.
    static func position(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        widen(String(format: String(localized: key), arguments: arguments))
    }

    /// Double-length pseudo-locale: the same words twice, marked, so a layout that only fits
    /// English fails a UI test. Off unless the test asks for it.
    private static func widen(_ value: String) -> String {
        guard pseudoLocale, !value.isEmpty else { return value }
        return "⟦\(value)\(value)⟧"
    }
}
