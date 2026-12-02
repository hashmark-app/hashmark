import XCTest
@testable import Hashmark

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

    /// Every key the code asks for is in its catalog: a string added without a translation fails
    /// here instead of showing English in a localized app. Menu titles must also be in
    /// MainMenu's `catalogKeys`, or they're never looked up.
    func testEveryKeyInTheCodeIsInItsCatalog() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func keys(of catalog: String) throws -> Set<String> {
            let data = try Data(contentsOf: root.appendingPathComponent(catalog))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return Set(try XCTUnwrap(object["strings"] as? [String: Any]).keys)
        }
        func literals(_ pattern: String, in text: String) -> [String] {
            let regex = try! NSRegularExpression(pattern: pattern)
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                Range(match.range(at: 1), in: text).map { String(text[$0]) }
            }.filter { !$0.contains("\\(") } // an interpolated literal isn't a fixed key
            .map { $0.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: "\n") }
            // A key of only format specifiers and punctuation ("%1$@ · %2$@") has nothing to translate.
            .filter { $0.replacingOccurrences(of: #"%(\d\$)?[@a-z]+"#, with: "", options: .regularExpression).contains(where: \.isLetter) }
        }
        let string = #""((?:[^"\\]|\\.)*)""#
        let calls = [#"L10n\.(?:text|format|position)\("#, #"modeLabel\("#, #"modeFormat\("#, #"localizedName\("#,
                     #"LocalizedStringResource = "#, #"IntentDescription\("#, #"@Parameter\(title: "#, #"shortTitle: "#]
        let targets: [(folders: [String], catalog: String)] = [
            (["Hashmark", "HashmarkCore"], "Hashmark/Resources/Localizable.xcstrings"),
            (["HashmarkiOS"], "HashmarkiOS/Localizable.xcstrings"),
        ]
        var checked = 0
        for target in targets {
            let catalog = try keys(of: target.catalog)
            for folder in target.folders {
                let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil))
                for case let url as URL in enumerator where url.pathExtension == "swift" {
                    let text = try String(contentsOf: url, encoding: .utf8)
                    for call in calls {
                        for key in literals(call + string, in: text) {
                            XCTAssertTrue(catalog.contains(key), "\(url.lastPathComponent): “\(key)” is not in \(target.catalog)")
                            checked += 1
                        }
                    }
                    // The localized error text of an intent: `var localizedStringResource … { "…" }`.
                    for key in literals(#"localizedStringResource: LocalizedStringResource \{\s*"# + string, in: text) {
                        XCTAssertTrue(catalog.contains(key), "\(url.lastPathComponent): “\(key)” is not in \(target.catalog)")
                        checked += 1
                    }
                }
            }
        }
        // Menu titles: every literal passed to `add` is looked up only when it is in catalogKeys.
        let menu = try String(contentsOf: root.appendingPathComponent("Hashmark/App/MainMenu.swift"), encoding: .utf8)
        let catalog = try keys(of: "Hashmark/Resources/Localizable.xcstrings")
        let listed = menu.components(separatedBy: "catalogKeys: Set<String> = [")[1].components(separatedBy: "]")[0]
        for title in literals(#"add\(\w+, "# + string, in: menu) + literals(#"NSMenu\(title: "# + string, in: menu) {
            XCTAssertTrue(listed.contains("\"\(title)\""), "menu title “\(title)” is not in MainMenu.catalogKeys")
            XCTAssertTrue(catalog.contains(title), "menu title “\(title)” is not in the catalog")
            checked += 1
        }
        let services = try keys(of: "Hashmark/Resources/ServicesMenu.xcstrings")
        let info = try String(contentsOf: root.appendingPathComponent("Hashmark/Resources/Info.plist"), encoding: .utf8)
        for title in literals(#"<key>default</key>\s*<string>([^<]*)</string>"#, in: info) {
            XCTAssertTrue(services.contains(title), "Services menu item “\(title)” is not in ServicesMenu.xcstrings")
        }
        XCTAssertGreaterThan(checked, 200)
    }

    /// Line and column numbers are positions: never grouped, whatever the locale. Grouped,
    /// line 1234 would read "Ln 1,234, Col 5".
    func testPositionsAreNotGrouped() {
        XCTAssertEqual(L10n.position("Ln %lld, Col %lld", Int64(12345), Int64(7)), "Ln 12345, Col 7")
        XCTAssertEqual(L10n.position("Line %lld", Int64(1234)), "Line 1234")
        XCTAssertEqual(L10n.position("%@, line %lld", "a.md", Int64(1000)), "a.md, line 1000")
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
