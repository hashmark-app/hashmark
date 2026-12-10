import XCTest

/// Accessibility audits of every main Mac screen, in light and dark, plus VoiceOver names
/// for every toolbar control. Issues are printed and written under HASHMARK_A11Y_LOG when set.
final class AccessibilityAuditUITests: XCTestCase {
    private var app: XCUIApplication!
    private var directory: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestSigning.requireSameTeam()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mdr-a11y-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        app?.terminate()
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func launch(appearance: String, open file: URL? = nil, mode: String? = nil, sidebar: Bool = false, sidebarTab: String? = nil) {
        app = XCUIApplication()
        app.launchArguments += ["-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["MDR_UI_TESTING"] = "1"
        app.launchEnvironment["MDR_APPEARANCE"] = appearance
        app.launchEnvironment["MDR_VIM"] = "0"
        app.launchEnvironment["MDR_REMOTE_MEDIA"] = "0"
        app.launchEnvironment["MDR_SIDEBAR"] = sidebar ? "1" : "0"
        if let file { app.launchEnvironment["MDR_OPEN_FILE"] = file.path }
        if let mode { app.launchEnvironment["MDR_VIEW_MODE"] = mode }
        if let sidebarTab { app.launchEnvironment["MDR_SIDEBAR_TAB"] = sidebarTab }
        app.launch()
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 15))
    }

    private func note(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try Data("# Tidepool\n\nA small note for the accessibility audit.\n\n## Install\n\nAdd the package.\n".utf8).write(to: url)
        return url
    }

    /// Document text is read as written. A hit-area issue on a run of that text is WebKit
    /// exposing a glyph, not a control with a target to enlarge.
    private func audit(_ name: String, ignoringDocumentText: Bool = false) throws {
        var lines: [String] = []
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            if ignoringDocumentText, issue.auditType == .hitRegion, element?.elementType == .staticText { return true }
            if ignoringDocumentText, issue.auditType == .sufficientElementDescription,
               issue.compactDescription.contains("human-readable"), element?.elementType == .staticText { return true }
            // The window title is system chrome in the title bar. Its contrast is the system's.
            if issue.auditType == .contrast, element?.elementType == .staticText,
               let value = element?.value as? String, self.app.windows[value].exists { return true }
            // AppKit's find bar and alert sheets report a parent/child mismatch with no element.
            if issue.auditType == .parentChild, element == nil { return true }
            // AppKit's own controls (the find bar's private groups) use an _NS: identifier.
            if let identifier = element?.identifier, identifier.hasPrefix("_NS:") { return true }
            // The find bar's match count is AppKit's own label.
            if issue.auditType == .contrast, element?.elementType == .staticText,
               let value = element?.value as? String, value.count <= 6, value.allSatisfy(\.isNumber) { return true }
            // A sheet dims the document behind it. That contrast is the system's dimming.
            // The same screens are audited with no sheet open.
            if issue.auditType == .contrast, self.app.sheets.firstMatch.exists, let element,
               !self.app.sheets.firstMatch.frame.contains(element.frame) { return true }
            // NSSavePanel is the system's sheet. Its labels are not Hashmark's.
            if element?.identifier == "whereLabel" || element?.identifier == "nameFieldLabel"
                || element?.identifier == "tagsLabel" || element?.identifier == "nameField" { return true }
            if let element, self.app.sheets.containing(.textField, identifier: "nameField").firstMatch.exists,
               self.app.sheets.firstMatch.frame.insetBy(dx: -8, dy: -8).contains(element.frame) { return true }
            let detail = element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier) value=\($0.value ?? "") title=\($0.title) role=\($0.value(forKey: "elementType") ?? "") desc=\($0.debugDescription.prefix(240)) frame=\($0.frame)" } ?? "no element"
            let line = "AUDIT \(name): \(issue.compactDescription) | \(detail)"
            lines.append(line)
            print(line)
            return false
        }
        let folder = ProcessInfo.processInfo.environment["HASHMARK_A11Y_LOG"] ?? NSTemporaryDirectory()
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("mac-\(name).log")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = lines.isEmpty ? "PASS \(name)\n" : lines.joined(separator: "\n") + "\n"
        try Data(body.utf8).write(to: url)
        // The UI-test host is sandboxed. The runner log is the copy the host can read.
        print("A11Y_BODY_BEGIN \(name)")
        print(body)
        print("A11Y_BODY_END \(name)")
        let attachment = XCTAttachment(string: body)
        attachment.name = "mac-\(name).log"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// An empty window's terminal tip: shown in light and dark, passes the audit, and once
    /// closed it isn't offered again (a new empty document has none).
    func testEmptyWindowTerminalTipLightAndDark() throws {
        for appearance in ["light", "dark"] {
            launch(appearance: appearance)
            // The first empty windows offer the import tip ("Drop a PDF or Word file here…") in the
            // same place; once that is retired the terminal tip shows. Either is the tip.
            let terminalTip = app.buttons["terminalTip"]
            let importTip = app.staticTexts["importTip"]
            XCTAssertTrue(terminalTip.waitForExistence(timeout: 15) || importTip.exists, "the tip in an empty \(appearance) window")
            let tip = terminalTip.exists ? terminalTip : importTip
            XCTAssertTrue(app.buttons["terminalTipClose"].exists, "a close button beside it")
            try audit("terminal-tip-\(appearance)")
            if appearance == "dark" {
                app.buttons["terminalTipClose"].click()
                expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: tip)
                waitForExpectations(timeout: 5)
                // File > New: another empty document (a tab or a window) doesn't offer it again.
                let documents = app.tabs.count
                app.typeKey("n", modifierFlags: .command)
                expectation(for: NSPredicate(format: "count > %d", documents), evaluatedWith: app.tabs)
                waitForExpectations(timeout: 10)
                _ = tip.waitForExistence(timeout: 3)
                XCTAssertFalse(terminalTip.exists || importTip.exists, "closed for good")
            }
            app.terminate()
        }
    }

    func testWelcomeLight() throws {
        let url = try note("welcome-light.md")
        launch(appearance: "light", open: url, mode: "1")
        XCTAssertTrue(app.staticTexts["Tidepool"].waitForExistence(timeout: 15) || app.webViews.firstMatch.staticTexts["Tidepool"].waitForExistence(timeout: 5), "the welcome document")
        try audit("welcome-light", ignoringDocumentText: true)
    }

    func testWelcomeDark() throws {
        let url = try note("welcome-dark.md")
        launch(appearance: "dark", open: url, mode: "1")
        XCTAssertTrue(app.staticTexts["Tidepool"].waitForExistence(timeout: 15) || app.webViews.firstMatch.staticTexts["Tidepool"].waitForExistence(timeout: 5))
        try audit("welcome-dark", ignoringDocumentText: true)
    }

    func testEditorLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("editor-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "0")
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            try audit("editor-\(appearance)")
            app.terminate()
        }
    }

    func testPreviewLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("preview-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "2")
            XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tidepool"].waitForExistence(timeout: 15))
            try audit("preview-\(appearance)", ignoringDocumentText: true)
            app.terminate()
        }
    }

    func testSplitLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("split-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "1")
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.firstMatch.staticTexts["Tidepool"].waitForExistence(timeout: 15))
            try audit("split-\(appearance)", ignoringDocumentText: true)
            app.terminate()
        }
    }

    func testFindBarLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("find-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "0")
            let editor = app.textViews["editor"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            editor.click()
            app.typeKey("f", modifierFlags: .command)
            XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5), "the find bar")
            try audit("find-\(appearance)")
            app.terminate()
        }
    }

    func testSettingsLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("settings-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "1")
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            app.menuBars.menuBarItems["View"].click()
            let item = app.menuItems["Set Word Goal…"]
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.click()
            XCTAssertTrue(app.sheets.staticTexts["Word goal for “settings-\(appearance).md”"].waitForExistence(timeout: 5) || app.dialogs.firstMatch.waitForExistence(timeout: 5), "the settings sheet")
            try audit("settings-\(appearance)")
            app.terminate()
        }
    }

    func testExportSheetLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("export-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "1")
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            app.typeKey("e", modifierFlags: [.command, .shift])
            XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 8), "the export sheet")
            try audit("export-\(appearance)")
            app.terminate()
        }
    }

    func testFilesListLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let url = try note("files-\(appearance).md")
            launch(appearance: appearance, open: url, mode: "1", sidebar: true, sidebarTab: "files")
            XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
            try audit("files-\(appearance)")
            app.terminate()
        }
    }

    /// Every toolbar control has a spoken name. Fails if a segment is only an image.
    func testToolbarButtonsHaveVoiceOverLabels() throws {
        let url = try note("toolbar.md")
        launch(appearance: "light", open: url, mode: "1")
        XCTAssertTrue(app.textViews["editor"].waitForExistence(timeout: 10))
        let names = ["Editor", "Split", "Preview", "Live", "Bold", "Italic", "Code", "Link", "Task", "Print", "Remote Media"]
        for name in names {
            let control = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5), "toolbar control \(name) has a VoiceOver label")
            XCTAssertFalse(control.label.isEmpty, "\(name) label")
        }
        let toggle = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the sidebar toggle has a VoiceOver label")
        XCTAssertFalse(toggle.label.isEmpty)
    }
}
