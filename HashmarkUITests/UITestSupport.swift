import Foundation
import Security
import XCTest

/// The UI tests hand the sandboxed app a document by path (`MDR_OPEN_FILE`) in the runner's own
/// container. macOS lets one sandboxed app read another app's container only when both carry
/// the same Team ID. An ad-hoc build (the default without `Config/Signing.local.xcconfig`)
/// has none, so the app can't open the file ("You don't have permission") and every test that
/// launches with a document fails the same way. Say that, rather than fail 30 tests with it.
enum UITestSigning {
    static func requireSameTeam() throws {
        let runner = teamIdentifier(of: nil)
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Hashmark.app")
        let app = teamIdentifier(of: appURL)
        guard let runner, let app, runner == app else {
            throw XCTSkip("""
                The runner (\(runner ?? "ad-hoc")) and Hashmark.app (\(app ?? "ad-hoc")) don't share a Team ID, so the sandboxed app \
                can't open the document this test puts in the runner's container. Copy \
                Config/Signing.local.xcconfig.example to Config/Signing.local.xcconfig, set your team, and rebuild.
                """)
        }
    }

    /// The Team ID a bundle is signed with; the running process when `url` is nil.
    static func teamIdentifier(of url: URL?) -> String? {
        var code: SecStaticCode?
        if let url {
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        } else {
            var running: SecCode?
            guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
                  SecCodeCopyStaticCode(running, [], &code) == errSecSuccess else { return nil }
        }
        guard let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
