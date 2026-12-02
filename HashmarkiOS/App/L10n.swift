import Foundation

/// User-facing copy for the iPhone and iPad reader. Keys live in `Localizable.xcstrings`.
enum L10n {
    static func text(_ key: String.LocalizationValue) -> String {
        String(localized: key)
    }

    static func format(_ key: String.LocalizationValue, _ arguments: CVarArg...) -> String {
        String(format: String(localized: key), locale: .current, arguments: arguments)
    }
}
