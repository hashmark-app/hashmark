import AppKit
import XCTest
@testable import Hashmark

/// The App Store app (Release) has no `hashmark` tool; its menu offers the docs instead of an
/// install. Debug builds embed the tool and keep Install / Uninstall.
final class CLIInstallerTests: XCTestCase {
    func testDebugBuildsEmbedTheTool() {
        XCTAssertTrue(CLIInstaller.isEmbedded, "Debug embeds Contents/Helpers/hashmark (HASHMARK_EMBED_CLI)")
    }

    func testWithoutTheToolTheMenuOffersTheDocs() {
        let install = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        XCTAssertTrue(CLIInstaller.validateInstall(install, embedded: false))
        XCTAssertEqual(install.title, L10n.text("Get the Command Line Tool…"))
        let uninstall = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        XCTAssertFalse(CLIInstaller.validateUninstall(uninstall, embedded: false))
        XCTAssertTrue(uninstall.isHidden)
        XCTAssertEqual(CLIInstaller.docsURL.absoluteString, "https://hashmarkmd.com/cli")
    }

    func testWithTheToolTheMenuInstalls() {
        let install = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        _ = CLIInstaller.validateInstall(install, embedded: true)
        XCTAssertTrue([L10n.text("Install Command Line Tool…"), L10n.text("Command Line Tool Installed")].contains(install.title))
        let uninstall = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        _ = CLIInstaller.validateUninstall(uninstall, embedded: true)
        XCTAssertFalse(uninstall.isHidden)
    }
}
