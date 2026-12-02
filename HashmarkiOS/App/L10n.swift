import Foundation

/// User-facing copy for the iPhone and iPad reader. Keys live in `Localizable.xcstrings`.
enum L10n {
    static var pseudoLocale: Bool {
        ProcessInfo.processInfo.environment["HASHMARK_PSEUDO_LOCALE"] == "1"
    }

    static func text(_ key: String.LocalizationValue) -> String {
        widen(String(localized: key))
    }

    static func format(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        widen(String(format: String(localized: key), locale: .current, arguments: arguments))
    }

    private static func widen(_ value: String) -> String {
        guard pseudoLocale, !value.isEmpty else { return value }
        return "⟦\(value)\(value)⟧"
    }
}
