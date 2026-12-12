import AppKit
import HashmarkCore

enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        main.addItem(submenu(appMenu()))
        main.addItem(submenu(fileMenu()))
        main.addItem(submenu(editMenu()))
        main.addItem(submenu(formatMenu()))
        main.addItem(submenu(viewMenu()))
        let window = windowMenu()
        main.addItem(submenu(window))
        NSApp.windowsMenu = window
        let help = helpMenu()
        main.addItem(submenu(help))
        NSApp.helpMenu = help
        return main
    }

    /// A literal menu title is a catalog key. A title already built with `L10n.format` is left as it is.
    private static func localizedTitle(_ title: String) -> String {
        guard Self.catalogKeys.contains(title) else { return title }
        return L10n.text(String.LocalizationValue(stringLiteral: title))
    }

    private static let catalogKeys: Set<String> = [
        "Install Command Line Tool…", "Uninstall Command Line Tool…", "Services", "Hide Others", "Show All",
        "New", "Import…", "New from Clipboard", "Open…", "Open Folder…", "Open Quickly…", "Command Palette…", "Clear Menu",
        "Close", "Save…", "Duplicate", "Rename…", "Move To…", "Revert to Saved", "Browse All Versions…",
        "Export as PDF…", "Export as HTML…", "Share…", "Page Setup…", "Print…", "Undo", "Redo", "Cut", "Copy",
        "Rich Text", "HTML", "Copy for AI",
        "Paste", "Paste and Match Style", "Delete", "Select All", "Find…", "Find and Replace…", "Find Next",
        "Find Previous", "Use Selection for Find", "Jump to Selection", "Show Spelling and Grammar",
        "Check Document Now", "Check Spelling While Typing", "Vim Key Bindings", "Bold", "Italic",
        "Strikethrough", "Inline Code", "Code Block", "Link", "Image", "Bulleted List", "Numbered List",
        "Task List", "Toggle Task Checkbox", "Quote", "Insert Table", "Insert Horizontal Rule",
        "Show Sidebar", "Hide Sidebar", "Outline", "Files", "Focus Mode", "Set Word Goal…", "Typewriter Scrolling",
        "Load Remote Images & Video", "Show Front Matter", "Make Text Bigger", "Make Text Smaller",
        "Actual Size", "Show Toolbar", "Customize Toolbar…", "Enter Full Screen", "Minimize", "Zoom",
        "Bring All to Front", "Markdown Reference", "Send Feedback…", "Report a Problem…",
        "File", "Edit", "Find", "Spelling and Grammar", "Format", "Heading", "View", "Preview Theme",
        "Window", "Help", "Open Recent", "Open Themes Folder", "Copy As",
    ]

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                            _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: localizedTitle(title), action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.tag = tag
        item.target = target
        menu.addItem(item)
        return item
    }

    private static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Hashmark"
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: appName)
        add(menu, L10n.format("About %@", appName), #selector(AppDelegate.showAbout(_:)))
        menu.addItem(.separator())
        add(menu, L10n.format("Make %@ the Default Markdown App", appName), #selector(AppDelegate.makeDefaultMarkdownApp(_:)))
        add(menu, L10n.text("Install Command Line Tool…"), #selector(AppDelegate.installCommandLineTool(_:)))
        add(menu, "Uninstall Command Line Tool…", #selector(AppDelegate.uninstallCommandLineTool(_:)))
        menu.addItem(.separator())
        let services = NSMenu(title: L10n.text("Services"))
        add(menu, "Services", nil).submenu = services
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        add(menu, L10n.format("Hide %@", appName), #selector(NSApplication.hide(_:)), "h")
        add(menu, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(menu, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        menu.addItem(.separator())
        add(menu, L10n.format("Quit %@", appName), #selector(NSApplication.terminate(_:)), "q")
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("File"))
        add(menu, "New", #selector(NSDocumentController.newDocument(_:)), "n")
        add(menu, "New from Clipboard", #selector(AppDelegate.newFromClipboard(_:)), "n", [.command, .option])
        add(menu, "Open…", #selector(NSDocumentController.openDocument(_:)), "o")
        add(menu, "Open Folder…", #selector(AppDelegate.openFolder(_:)), "o", [.command, .option])
        add(menu, "Open Quickly…", #selector(AppDelegate.openQuickly(_:)), "o", [.command, .shift])
        add(menu, "Command Palette…", #selector(AppDelegate.showCommandPalette(_:)), "p", [.command, .shift])
        let recent = NSMenu(title: L10n.text("Open Recent"))
        add(recent, "Clear Menu", #selector(NSDocumentController.clearRecentDocuments(_:)), modifiers: [])
        add(menu, "Open Recent", nil).submenu = recent
        add(menu, "Import…", #selector(AppDelegate.importDocuments(_:)), "i", [.command, .shift])
        menu.addItem(.separator())
        add(menu, "Close", #selector(NSWindow.performClose(_:)), "w")
        add(menu, "Save…", #selector(NSDocument.save(_:)), "s")
        add(menu, "Duplicate", #selector(NSDocument.duplicate(_:)), "s", [.command, .shift])
        add(menu, "Rename…", #selector(NSDocument.rename(_:)))
        add(menu, "Move To…", #selector(NSDocument.move(_:)))
        add(menu, "Revert to Saved", #selector(NSDocument.revertToSaved(_:)))
        add(menu, "Browse All Versions…", #selector(NSDocument.browseVersions(_:)))
        menu.addItem(.separator())
        add(menu, "Export as PDF…", #selector(DocumentWindowController.exportPDF(_:)), "e", [.command, .shift])
        add(menu, "Export as HTML…", #selector(DocumentWindowController.exportHTML(_:)))
        add(menu, "Share…", #selector(DocumentWindowController.shareDocument(_:)))
        menu.addItem(.separator())
        add(menu, "Page Setup…", #selector(NSDocument.runPageLayout(_:)), "p", [.command, .shift, .option])
        add(menu, "Print…", #selector(NSDocument.printDocument(_:)), "p")
        return menu
    }

    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector?, modifiers: NSEvent.ModifierFlags) {
        add(menu, title, action, "", modifiers)
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("Edit"))
        add(menu, "Undo", Selector(("undo:")), "z")
        add(menu, "Redo", Selector(("redo:")), "z", [.command, .shift])
        menu.addItem(.separator())
        add(menu, "Cut", #selector(NSText.cut(_:)), "x")
        add(menu, "Copy", #selector(NSText.copy(_:)), "c")
        let copyAs = NSMenu(title: L10n.text("Copy As"))
        add(copyAs, "Rich Text", #selector(DocumentWindowController.copyAsRichText(_:)), "c", [.command, .option, .shift])
        add(copyAs, "HTML", #selector(DocumentWindowController.copyAsHTML(_:)))
        add(menu, "Copy As", nil).submenu = copyAs
        add(menu, "Copy for AI", #selector(DocumentWindowController.copyForAI(_:)), "a", [.command, .shift])
        add(menu, "Paste", #selector(NSText.paste(_:)), "v")
        add(menu, "Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift])
        add(menu, "Delete", #selector(NSText.delete(_:)), modifiers: [])
        add(menu, "Select All", #selector(NSText.selectAll(_:)), "a")
        menu.addItem(.separator())

        let find = NSMenu(title: L10n.text("Find"))
        add(find, "Find…", #selector(NSTextView.performFindPanelAction(_:)), "f", tag: Int(NSFindPanelAction.showFindPanel.rawValue))
        add(find, "Find and Replace…", #selector(NSTextView.performFindPanelAction(_:)), "f", [.command, .option], tag: 12)
        add(find, "Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g", tag: Int(NSFindPanelAction.next.rawValue))
        add(find, "Find Previous", #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift], tag: Int(NSFindPanelAction.previous.rawValue))
        add(find, "Use Selection for Find", #selector(NSTextView.performFindPanelAction(_:)), "e", tag: Int(NSFindPanelAction.setFindString.rawValue))
        add(find, "Jump to Selection", #selector(NSResponder.centerSelectionInVisibleArea(_:)), "j")
        add(menu, "Find", nil).submenu = find

        let spelling = NSMenu(title: L10n.text("Spelling and Grammar"))
        add(spelling, "Show Spelling and Grammar", #selector(NSText.showGuessPanel(_:)), ":")
        add(spelling, "Check Document Now", #selector(NSText.checkSpelling(_:)), ";")
        spelling.addItem(.separator())
        add(spelling, "Check Spelling While Typing", #selector(NSTextView.toggleContinuousSpellChecking(_:)))
        add(menu, "Spelling and Grammar", nil).submenu = spelling
        menu.addItem(.separator())
        add(menu, "Vim Key Bindings", #selector(AppDelegate.toggleVimMode(_:)), "v", [.command, .control])
        return menu
    }

    private static func formatMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("Format"))
        add(menu, "Bold", #selector(MarkdownTextView.formatBold(_:)), "b")
        add(menu, "Italic", #selector(MarkdownTextView.formatItalic(_:)), "i")
        add(menu, "Strikethrough", #selector(MarkdownTextView.formatStrikethrough(_:)), "x", [.command, .shift])
        add(menu, "Inline Code", #selector(MarkdownTextView.formatInlineCode(_:)), "c", [.command, .shift])
        add(menu, "Code Block", #selector(MarkdownTextView.formatCodeBlock(_:)), "c", [.command, .option])
        add(menu, "Link", #selector(MarkdownTextView.formatLink(_:)), "k")
        add(menu, "Image", #selector(MarkdownTextView.formatImage(_:)), "k", [.command, .shift])
        menu.addItem(.separator())
        let headings = NSMenu(title: L10n.text("Heading"))
        for level in 1...6 {
            add(headings, L10n.format("Heading %lld", level), #selector(MarkdownTextView.formatHeading(_:)), "\(level)", [.command, .option], tag: level)
        }
        add(menu, "Heading", nil).submenu = headings
        add(menu, "Bulleted List", #selector(MarkdownTextView.formatBulletList(_:)), "l", [.command, .shift])
        add(menu, "Numbered List", #selector(MarkdownTextView.formatNumberedList(_:)), "7", [.command, .shift])
        add(menu, "Task List", #selector(MarkdownTextView.formatTaskList(_:)), "u", [.command, .shift])
        add(menu, "Toggle Task Checkbox", #selector(MarkdownTextView.toggleTaskAtCaret(_:)), "\r", [.command])
        add(menu, "Quote", #selector(MarkdownTextView.formatQuote(_:)), "'", [.command])
        menu.addItem(.separator())
        add(menu, "Insert Table", #selector(MarkdownTextView.insertTable(_:)))
        add(menu, "Insert Horizontal Rule", #selector(MarkdownTextView.insertHorizontalRule(_:)))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("View"))
        for mode in ViewMode.allCases {
            add(menu, mode.title, #selector(DocumentWindowController.setViewMode(_:)), "\(mode.rawValue + 1)", tag: mode.rawValue)
        }
        menu.addItem(.separator())
        add(menu, "Show Sidebar", #selector(DocumentWindowController.toggleOutlineSidebar(_:)), "s", [.command, .control])
        add(menu, "Outline", #selector(DocumentWindowController.showOutline(_:)), "o", [.command, .control])
        add(menu, "Files", #selector(DocumentWindowController.showFiles(_:)), "f", [.command, .control, .shift])
        menu.addItem(.separator())
        add(menu, "Focus Mode", #selector(DocumentWindowController.toggleFocusMode(_:)), "f", [.command, .shift])
        add(menu, "Set Word Goal…", #selector(DocumentWindowController.setWordGoal(_:)))
        add(menu, "Typewriter Scrolling", #selector(DocumentWindowController.toggleTypewriterMode(_:)), "t", [.command, .shift])
        let themes = NSMenu(title: L10n.text("Preview Theme"))
        themes.delegate = ThemeMenuDelegate.shared
        add(menu, "Preview Theme", nil).submenu = themes
        menu.addItem(.separator())
        add(menu, "Load Remote Images & Video", #selector(DocumentWindowController.toggleRemoteImages(_:)))
        add(menu, "Show Front Matter", #selector(DocumentWindowController.toggleFrontMatter(_:)))
        menu.addItem(.separator())
        add(menu, "Make Text Bigger", #selector(DocumentWindowController.makeTextBigger(_:)), "+")
        add(menu, "Make Text Smaller", #selector(DocumentWindowController.makeTextSmaller(_:)), "-")
        add(menu, "Actual Size", #selector(DocumentWindowController.makeTextStandardSize(_:)), "0")
        menu.addItem(.separator())
        add(menu, "Show Toolbar", #selector(NSWindow.toggleToolbarShown(_:)), "t", [.command, .option])
        add(menu, "Customize Toolbar…", #selector(NSWindow.runToolbarCustomizationPalette(_:)))
        menu.addItem(.separator())
        add(menu, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("Window"))
        add(menu, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(menu, "Zoom", #selector(NSWindow.performZoom(_:)))
        menu.addItem(.separator())
        add(menu, "Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: L10n.text("Help"))
        add(menu, "Markdown Reference", #selector(AppDelegate.showMarkdownReference(_:)), "?")
        menu.addItem(.separator())
        add(menu, "Send Feedback…", #selector(AppDelegate.sendFeedback(_:)))
        add(menu, "Report a Problem…", #selector(AppDelegate.reportProblem(_:)))
        add(menu, L10n.format("%@ on GitHub", appName), #selector(AppDelegate.openGitHub(_:)))
        return menu
    }
}

/// Rebuilds View ▸ Preview Theme each time it opens, so new theme files show up.
final class ThemeMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = ThemeMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for theme in PreviewThemes.builtIn {
            let item = NSMenuItem(title: theme.name, action: #selector(DocumentWindowController.selectPreviewTheme(_:)), keyEquivalent: "")
            item.representedObject = theme.id
            menu.addItem(item)
        }
        let custom = PreviewThemes.customThemes()
        if !custom.isEmpty {
            menu.addItem(.separator())
            for theme in custom {
                let item = NSMenuItem(title: theme.name, action: #selector(DocumentWindowController.selectPreviewTheme(_:)), keyEquivalent: "")
                item.representedObject = theme.id
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: L10n.text("Open Themes Folder"), action: #selector(AppDelegate.openThemesFolder(_:)), keyEquivalent: ""))
    }
}
