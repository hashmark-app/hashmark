import XCTest

/// Every bundle that ships inside the app (the app and its Quick Look extensions) is
/// called Hashmark, and nothing user-visible still carries the old "Markdown Reader" name.
final class BundleNamingTests: XCTestCase {
    private var shippedBundles: [URL] {
        let app = Bundle.main.bundleURL
        let plugins = app.appendingPathComponent("Contents/PlugIns")
        let extensions = ((try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "appex" }
        return [app] + extensions
    }

    func testEveryShippedBundleIsNamedHashmark() throws {
        let bundles = shippedBundles
        XCTAssertEqual(bundles.count, 4, "app + Quick Look preview + thumbnail + Spotlight extensions: \(bundles.map(\.lastPathComponent))")
        for url in bundles {
            let info = try XCTUnwrap(Bundle(url: url)?.infoDictionary, url.lastPathComponent)
            XCTAssertEqual(info["CFBundleName"] as? String, "Hashmark", "CFBundleName of \(url.lastPathComponent)")
            XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Hashmark", "CFBundleDisplayName of \(url.lastPathComponent)")
        }
    }

    func testNoOldNameAnywhereInShippedInfoPlists() throws {
        func strings(_ value: Any) -> [String] {
            switch value {
            case let s as String: return [s]
            case let a as [Any]: return a.flatMap(strings)
            case let d as [String: Any]: return d.keys.map { $0 } + d.values.flatMap(strings)
            default: return []
            }
        }
        for url in shippedBundles {
            let info = try XCTUnwrap(Bundle(url: url)?.infoDictionary)
            for text in strings(info) {
                XCTAssertNil(text.range(of: #"markdown[ -]?reader"#, options: [.regularExpression, .caseInsensitive]),
                             "\(url.lastPathComponent) Info.plist still says \"\(text)\"")
            }
        }
    }
}
