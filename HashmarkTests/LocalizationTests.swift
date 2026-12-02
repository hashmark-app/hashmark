import XCTest

/// Every catalog key has a translation in every shipping language. The catalogs are the contract:
/// a missing language fails here, before a user sees English in a localized menu.
final class LocalizationTests: XCTestCase {
    private let languages = ["en", "es", "fr", "de", "ja", "zh-Hans", "pt-BR", "ko", "it"]

    func testEveryCatalogKeyHasEveryLanguage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let catalogs = [
            "Hashmark/Resources/Localizable.xcstrings",
            "Hashmark/Resources/InfoPlist.xcstrings",
            "HashmarkiOS/Localizable.xcstrings",
            "HashmarkiOS/InfoPlist.xcstrings",
            "HashmarkQuickLook/InfoPlist.xcstrings",
            "HashmarkThumbnail/InfoPlist.xcstrings",
            "Hashmark/Resources/ServicesMenu.xcstrings",
        ]
        var checked = 0
        for relative in catalogs {
            let url = root.appendingPathComponent(relative)
            let data = try Data(contentsOf: url)
            let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], relative)
            XCTAssertEqual(catalog["sourceLanguage"] as? String, "en", relative)
            let strings = try XCTUnwrap(catalog["strings"] as? [String: Any], relative)
            XCTAssertFalse(strings.isEmpty, relative)
            for (key, raw) in strings {
                let entry = try XCTUnwrap(raw as? [String: Any])
                let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], "\(relative) \(key)")
                for language in languages {
                    let localization = try XCTUnwrap(localizations[language] as? [String: Any], "\(relative) missing \(language) for \(key)")
                    let unit = try XCTUnwrap(localization["stringUnit"] as? [String: Any])
                    let value = try XCTUnwrap(unit["value"] as? String)
                    XCTAssertFalse(value.isEmpty, "\(relative) empty \(language) for \(key)")
                    checked += 1
                }
                if key.contains("Hashmark") {
                    for language in languages where language != "en" {
                        let value = ((localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                        XCTAssertTrue(value?.contains("Hashmark") == true, "\(relative) \(language) dropped the brand in \(key)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 200 * languages.count)
    }

    func testDevelopmentLanguageStaysEnglish() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Hashmark/Resources/Localizable.xcstrings")
        let data = try Data(contentsOf: url)
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: Any])
        func value(_ key: String, _ language: String) -> String? {
            let entry = strings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
        XCTAssertEqual(value("File", "en"), "File")
        XCTAssertEqual(value("File", "es"), "Archivo", "the Mac File menu uses Apple’s Spanish name")
        XCTAssertEqual(value("Edit", "de"), "Bearbeiten")
        XCTAssertEqual(value("Quit %@", "ja"), "%@を終了")
        XCTAssertEqual(value("Window", "fr"), "Fenêtre")
    }
}
