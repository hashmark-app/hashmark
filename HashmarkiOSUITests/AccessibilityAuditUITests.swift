import XCTest

/// Accessibility audits of the iPhone and iPad reader screens, in light and dark, plus
/// VoiceOver names for every toolbar button. Issues are printed and written under
/// HASHMARK_A11Y_LOG when set.
final class AccessibilityAuditUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func reader(appearance: String, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = appearance
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        XCTAssertTrue(app.webViews["reader.page"].staticTexts["Tidepool"].waitForExistence(timeout: 20))
        return app
    }

    private func browser(appearance: String, textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = appearance
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launch()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 15) || app.otherElements.firstMatch.waitForExistence(timeout: 15))
        return app
    }

    private func audit(_ app: XCUIApplication, _ name: String) throws {
        let page = app.webViews["reader.page"]
        var lines: [String] = []
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            // A hit-area issue on the document's own text is WebKit exposing a glyph, not a control.
            if issue.auditType == .hitRegion, let element, element.elementType == .staticText,
               page.exists, page.staticTexts.matching(NSPredicate(format: "label == %@", element.label)).count > 0 { return true }
            if issue.auditType == .sufficientElementDescription, issue.compactDescription.contains("human-readable"),
               let element, element.elementType == .staticText,
               page.exists, page.staticTexts.matching(NSPredicate(format: "label == %@", element.label)).count > 0 { return true }
            // The document browser is the system's (UIDocumentBrowserViewController): its own
            // controls, such as the list view's column headers, use a DOC. identifier.
            if let identifier = element?.identifier, identifier.hasPrefix("DOC.") { return true }
            let line = "AUDIT \(name): \(issue.compactDescription) | \(element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier)" } ?? "no element")"
            lines.append(line)
            print(line)
            return false
        }
        let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let folder = ProcessInfo.processInfo.environment["HASHMARK_A11Y_LOG"] ?? NSTemporaryDirectory()
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent("\(idiom)-\(name).log")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let body = lines.isEmpty ? "PASS \(name)\n" : lines.joined(separator: "\n") + "\n"
        try Data(body.utf8).write(to: url)
        print("A11Y_BODY_BEGIN \(idiom)-\(name)")
        print(body)
        print("A11Y_BODY_END \(idiom)-\(name)")
        let attachment = XCTAttachment(string: body)
        attachment.name = "\(idiom)-\(name).log"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testReaderLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let app = reader(appearance: appearance)
            try audit(app, "reader-\(appearance)")
            app.terminate()
        }
    }

    func testOutlineLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let app = reader(appearance: appearance)
            app.buttons["Outline"].tap()
            XCTAssertTrue(app.cells["Install, heading level 2"].waitForExistence(timeout: 8), "the sample outline")
            try audit(app, "outline-\(appearance)")
            app.terminate()
        }
    }

    func testFilesListLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let app = browser(appearance: appearance)
            try audit(app, "files-\(appearance)")
            app.terminate()
        }
    }

    func testSettingsLightAndDark() throws {
        for appearance in ["light", "dark"] {
            let app = reader(appearance: appearance)
            app.buttons["More"].tap()
            XCTAssertTrue(app.buttons["Load Remote Images"].waitForExistence(timeout: 5) || app.menuItems["Load Remote Images"].waitForExistence(timeout: 5), "the settings menu")
            try audit(app, "settings-\(appearance)")
            app.terminate()
        }
    }

    /// Same screens at the largest accessibility text size. A control that clips or overlaps
    /// only when type is this large fails here, not only in the default size.
    func testLargestTextOnEveryScreen() throws {
        let category = "UICTContentSizeCategoryAccessibilityXXXL"
        let readerApp = reader(appearance: "light", textSize: category)
        try audit(readerApp, "reader-largest")
        readerApp.terminate()

        let outlineApp = reader(appearance: "light", textSize: category)
        outlineApp.buttons["Outline"].tap()
        XCTAssertTrue(outlineApp.cells["Install, heading level 2"].waitForExistence(timeout: 8))
        try audit(outlineApp, "outline-largest")
        outlineApp.terminate()

        let filesApp = browser(appearance: "light", textSize: category)
        try audit(filesApp, "files-largest")
        filesApp.terminate()

        let settingsApp = reader(appearance: "light", textSize: category)
        settingsApp.buttons["More"].tap()
        XCTAssertTrue(settingsApp.buttons["Load Remote Images"].waitForExistence(timeout: 5)
                      || settingsApp.menuItems["Load Remote Images"].waitForExistence(timeout: 5))
        try audit(settingsApp, "settings-largest")
        settingsApp.terminate()
    }

    /// Every button and image VoiceOver can reach has a localized spoken name. A system symbol
    /// with no label is an empty string or the symbol's own name; neither is a label.
    func testEveryButtonAndImageHasALocalizedLabel() throws {
        for appearance in ["light", "dark"] {
            let readerApp = reader(appearance: appearance)
            assertLabeled(readerApp, "reader-\(appearance)")
            readerApp.terminate()

            let outlineApp = reader(appearance: appearance)
            outlineApp.buttons["Outline"].tap()
            XCTAssertTrue(outlineApp.cells["Install, heading level 2"].waitForExistence(timeout: 8))
            assertLabeled(outlineApp, "outline-\(appearance)")
            outlineApp.terminate()

            let filesApp = browser(appearance: appearance)
            assertLabeled(filesApp, "files-\(appearance)")
            filesApp.terminate()
        }
    }

    private func assertLabeled(_ app: XCUIApplication, _ name: String) {
        // The file list is UIDocumentBrowserViewController. Its file icons are the system's
        // (no identifier, empty label) and Hashmark cannot set them. The audit already ignores
        // controls whose identifier starts with DOC. App buttons and images have an identifier.
        let ours: (XCUIElement) -> Bool = { element in
            element.exists && element.isHittable && !element.identifier.isEmpty && !element.identifier.hasPrefix("DOC.")
        }
        let buttons = app.buttons.allElementsBoundByIndex.filter(ours)
        let images = app.images.allElementsBoundByIndex.filter(ours)
        // More opens a menu. Its actions are menu items, not buttons, and they still need a name.
        let menuItems = app.menuItems.allElementsBoundByIndex.filter { $0.exists }
        // On iPhone the outline is a sheet of heading cells. Those cells are the controls.
        let cells = app.cells.allElementsBoundByIndex.filter { $0.exists && $0.isHittable && !$0.label.isEmpty }
        let controls = buttons + images + menuItems + cells
        XCTAssertFalse(controls.isEmpty, "\(name) has app controls to label")
        var failures: [String] = []
        for element in controls {
            let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let kind = element.elementType == .image ? "image" : element.elementType == .menuItem ? "menu item" : "button"
            if label.isEmpty || label.hasPrefix("button") || Self.symbolNames.contains(label) {
                failures.append("\(kind) id=\(element.identifier) label='\(element.label)'")
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(name) unlabeled: \(failures.joined(separator: "; "))")
    }

    /// SF Symbol names, which are what an unlabeled bar button speaks.
    private static let symbolNames: Set<String> = [
        "list.bullet.indent", "ellipsis.circle", "xmark", "chevron.left", "photo",
    ]

    /// Dynamic Type: at an accessibility text size the document's text grows (the page uses
    /// -apple-system-body), and the outline's rows grow with it.
    func testTextFollowsDynamicType() throws {
        func sizes(_ category: String?) -> (paragraph: CGFloat, row: CGFloat) {
            let app = XCUIApplication()
            app.launchEnvironment["HASHMARK_UITEST_SAMPLE"] = "1"
            app.launchEnvironment["HASHMARK_UITEST_APPEARANCE"] = "light"
            if let category { app.launchArguments += ["-UIPreferredContentSizeCategoryName", category] }
            app.launch()
            let paragraph = app.webViews["reader.page"].staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'A small library'")).firstMatch
            XCTAssertTrue(paragraph.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1)
            let text = paragraph.frame.height
            app.buttons["Outline"].tap()
            let row = app.cells["Install, heading level 2"]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            let height = row.frame.height
            app.terminate()
            return (text, height)
        }
        let standard = sizes(nil)
        let large = sizes("UICTContentSizeCategoryAccessibilityL")
        XCTAssertGreaterThan(large.paragraph, standard.paragraph * 1.3, "document text grows: \(standard) → \(large)")
        XCTAssertGreaterThan(large.row, standard.row * 1.2, "outline rows grow: \(standard) → \(large)")
    }

    /// Every reader toolbar button has a spoken name.
    func testToolbarButtonsHaveVoiceOverLabels() throws {
        let app = reader(appearance: "light")
        for name in ["Close Document", "Outline", "More"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "toolbar button \(name)")
            XCTAssertFalse(button.label.isEmpty)
        }
    }
}
