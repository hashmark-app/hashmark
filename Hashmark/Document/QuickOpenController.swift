import AppKit
import HashmarkCore

/// Finds markdown files near the open documents, by name and by content.
enum QuickOpenIndex {
    static let skippedFolders: Set<String> = ["node_modules", ".git", "DerivedData", "Pods", ".build", "build", ".Trash"]
    static let maxFiles = 5_000
    static let maxDepth = 8
    static let scanBudget: TimeInterval = 2
    static let maxSearchableBytes = 2 * 1024 * 1024

    /// Folders to search: the active document's folder, then recent documents' folders.
    @MainActor static func roots() -> [URL] {
        var roots: [URL] = []
        let current = (NSApp.keyWindow?.windowController?.document as? NSDocument)?.fileURL
            ?? (NSDocumentController.shared.currentDocument?.fileURL)
        let candidates = [current].compactMap { $0 } + NSDocumentController.shared.recentDocumentURLs
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        for url in candidates {
            let folder = url.deletingLastPathComponent().standardizedFileURL
            // Never crawl the whole disk or home folder.
            guard folder.path != "/", folder.path != home, folder.path.count > 1 else { continue }
            if roots.contains(where: { folder.path.hasPrefix($0.path + "/") || $0 == folder }) { continue }
            roots.removeAll { $0.path.hasPrefix(folder.path + "/") }
            roots.append(folder)
        }
        return Array(roots.prefix(12))
    }

    static func fileCount(_ count: Int) -> String {
        count == 1 ? L10n.text("1 Markdown file") : L10n.format("%lld Markdown files", count)
    }

    static func searchStatus(files: Int, matches: Int) -> String {
        let filesText = fileCount(files)
        let matchesText = matches == 1 ? L10n.text("1 text match") : L10n.format("%lld text matches", matches)
        return L10n.format("%1$@ · %2$@", filesText, matchesText)
    }

    static func markdownFiles(in roots: [URL]) -> [URL] {
        let start = Date()
        var files: [URL] = []
        var seen = Set<String>()
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in enumerator {
                if files.count >= maxFiles || Date().timeIntervalSince(start) > scanBudget { return files }
                if enumerator.level > maxDepth { enumerator.skipDescendants(); continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true {
                    if skippedFolders.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                    continue
                }
                guard MediaImporter.markdownExtensions.contains(url.pathExtension.lowercased()) else { continue }
                let path = url.standardizedFileURL.path
                if seen.insert(path).inserted { files.append(url.standardizedFileURL) }
            }
        }
        return files
    }

    /// Subsequence ("fuzzy") match score of `query` against `candidate`, higher is better; nil = no match.
    static func score(_ query: String, _ candidate: String) -> Int? {
        let q = Array(query.lowercased()), c = Array(candidate.lowercased())
        guard !q.isEmpty else { return 0 }
        var score = 0, qi = 0, last = -2
        for (ci, ch) in c.enumerated() where qi < q.count && ch == q[qi] {
            score += 1
            if ci == last + 1 { score += 4 }                     // consecutive characters
            if ci == 0 || "/ -_.".contains(c[ci - 1]) { score += 6 } // start of a word
            last = ci
            qi += 1
        }
        guard qi == q.count else { return nil }
        return score * 100 / max(c.count, 1) + score * 10
    }

    struct ContentHit: Equatable {
        let url: URL
        let line: Int
        let snippet: String
    }

    /// Case-insensitive full-text search across `files`.
    static func search(_ query: String, in files: [URL], limit: Int = 60, isCancelled: () -> Bool = { false }) -> [ContentHit] {
        guard query.count >= 2 else { return [] }
        var hits: [ContentHit] = []
        for url in files {
            if isCancelled() || hits.count >= limit { break }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxSearchableBytes,
                  let data = try? Data(contentsOf: url), let text = try? MarkdownDocument.decode(data),
                  text.range(of: query, options: .caseInsensitive) != nil else { continue }
            var lineNumber = 0
            text.enumerateLines { line, stop in
                lineNumber += 1
                if line.range(of: query, options: .caseInsensitive) != nil {
                    let snippet = line.trimmingCharacters(in: .whitespaces)
                    hits.append(ContentHit(url: url, line: lineNumber, snippet: String(snippet.prefix(160))))
                    if hits.count >= limit { stop = true }
                    if hits.filter({ $0.url == url }).count >= 5 { stop = true }
                }
            }
        }
        return hits
    }
}

/// Spotlight-style panel: type to filter files by name; text inside files is searched too.
final class QuickOpenController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = QuickOpenController()

    private struct Row {
        let url: URL
        let title: String
        let subtitle: String
        let line: Int?
    }

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "")
    private var files: [URL] = []
    private var roots: [URL] = []
    private var rows: [Row] = []
    private var nameRows: [Row] = []
    private var searchGeneration = 0
    /// Read from the search queue to cancel stale searches.
    private let latestGeneration = LockedInt()
    private let searchQueue = DispatchQueue(label: "QuickOpen.search", qos: .userInitiated)

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 420),
                            styleMask: [.titled, .closable, .fullSizeContentView, .resizable],
                            backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.title = L10n.text("Open Quickly")
        super.init(window: panel)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildUI() {
        guard let content = window?.contentView else { return }
        searchField.placeholderString = L10n.text("Open file or search text in files")
        searchField.font = .systemFont(ofSize: 18)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityIdentifier("quickOpenField")
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.style = .inset
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(openSelected)
        tableView.setAccessibilityIdentifier("quickOpenResults")
        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(searchField)
        content.addSubview(scroll)
        content.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 30),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: statusLabel.topAnchor, constant: -6),
            statusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            statusLabel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
        ])
    }

    func show() {
        guard let panel = window else { return }
        roots = QuickOpenIndex.roots()
        files = []
        searchField.stringValue = ""
        update()
        if let parent = NSApp.keyWindow, parent !== panel {
            let frame = parent.frame
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - panel.frame.height - 80))
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
        statusLabel.stringValue = roots.isEmpty ? L10n.text("Open or save a document to search its folder.") : L10n.text("Searching…")
        let roots = self.roots
        searchQueue.async { [weak self] in
            let found = QuickOpenIndex.markdownFiles(in: roots)
            DispatchQueue.main.async {
                guard let self else { return }
                self.files = found
                self.update()
            }
        }
    }

    // MARK: Filtering

    func controlTextDidChange(_ obj: Notification) { update() }

    private func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let folder = url.deletingLastPathComponent().path
        return folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder
    }

    private func update() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        let scored: [(URL, Int)] = files.compactMap { url in
            if query.isEmpty { return (url, 0) }
            let relative = roots.first(where: { url.path.hasPrefix($0.path + "/") })
                .map { String(url.path.dropFirst($0.path.count + 1)) } ?? url.lastPathComponent
            guard let nameScore = QuickOpenIndex.score(query, url.lastPathComponent) ?? QuickOpenIndex.score(query, relative).map({ $0 / 2 })
            else { return nil }
            return (url, nameScore)
        }
        let sorted = query.isEmpty
            ? scored.sorted { $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
            : scored.sorted { $0.1 > $1.1 }
        nameRows = sorted.prefix(100).map { Row(url: $0.0, title: $0.0.lastPathComponent, subtitle: displayPath($0.0), line: nil) }
        rows = nameRows
        reloadTable()
        statusLabel.stringValue = files.isEmpty ? statusLabel.stringValue : QuickOpenIndex.fileCount(files.count)

        // Full-text search runs in the background and appends its results.
        searchGeneration += 1
        let generation = searchGeneration
        latestGeneration.value = generation
        guard query.count >= 3, !files.isEmpty else { return }
        let files = self.files
        searchQueue.async { [weak self] in
            guard let latest = self?.latestGeneration else { return }
            let hits = QuickOpenIndex.search(query, in: files) { latest.value != generation }
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == generation else { return }
                let contentRows = hits.map { hit in
                    Row(url: hit.url, title: hit.snippet, subtitle: L10n.format("%@ — line %lld", hit.url.lastPathComponent, hit.line), line: hit.line)
                }
                self.rows = self.nameRows + contentRows
                self.reloadTable()
                self.statusLabel.stringValue = QuickOpenIndex.searchStatus(files: files.count, matches: hits.count)
            }
        }
    }

    private func reloadTable() {
        tableView.reloadData()
        if !rows.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(1); return true
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(-1); return true
        case #selector(NSResponder.insertNewline(_:)):
            openSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            window?.orderOut(nil); return true
        default:
            return false
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !rows.isEmpty else { return }
        let row = max(0, min(rows.count - 1, tableView.selectedRow + delta))
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    @objc private func openSelected() {
        let index = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard rows.indices.contains(index) else { return NSSound.beep() }
        let row = rows[index]
        window?.orderOut(nil)
        NSDocumentController.shared.openDocument(withContentsOf: row.url, display: true) { document, _, error in
            if let error { NSApp.presentError(error); return }
            if let line = row.line, let controller = (document as? MarkdownDocument)?.mainController {
                DispatchQueue.main.async { controller.reveal(line: line) }
            }
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("QuickOpenCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? QuickOpenCell ?? QuickOpenCell(identifier: id)
        let item = rows[row]
        let icon = NSImage(systemSymbolName: item.line == nil ? "doc.text" : "text.magnifyingglass", accessibilityDescription: nil)
        cell.configure(title: item.title, subtitle: item.subtitle, image: icon)
        return cell
    }
}

final class QuickOpenCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        for view in [title, subtitle, icon] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        subtitle.lineBreakMode = .byTruncatingMiddle
        icon.contentTintColor = .secondaryLabelColor
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            subtitle.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
        ])
        textField = title
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, subtitle: String, image: NSImage?) {
        self.title.stringValue = title
        self.subtitle.stringValue = subtitle
        icon.image = image
    }
}

final class LockedInt: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0
    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }
}

// MARK: - Command palette

/// ⇧⌘P: every menu command available right now, searchable by name.
final class CommandPaletteController: NSWindowController, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = CommandPaletteController()

    struct Command {
        let title: String
        let path: String
        let shortcut: String
        let item: NSMenuItem
    }

    private let searchField = NSSearchField()
    private let tableView = NSTableView()
    private var commands: [Command] = []
    private var rows: [Command] = []
    private weak var targetWindow: NSWindow?

    init() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                            styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: true)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = true
        panel.title = L10n.text("Command Palette")
        super.init(window: panel)
        guard let content = panel.contentView else { return }
        searchField.placeholderString = L10n.text("Type a command")
        searchField.font = .systemFont(ofSize: 18)
        searchField.delegate = self
        searchField.setAccessibilityIdentifier("commandPaletteField")
        searchField.translatesAutoresizingMaskIntoConstraints = false
        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("command")))
        tableView.headerView = nil
        tableView.rowHeight = 40
        tableView.style = .inset
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(runSelected)
        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(searchField)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 30),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Menu commands that are enabled for the current key window, validated like the real menus.
    static func availableCommands(in menu: NSMenu? = NSApp.mainMenu, path: [String] = []) -> [Command] {
        guard let menu else { return [] }
        menu.delegate?.menuNeedsUpdate?(menu)
        var result: [Command] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            if let submenu = item.submenu {
                if submenu.title == "Open Recent" || submenu === NSApp.servicesMenu { continue }
                result += availableCommands(in: submenu, path: path + [item.title])
                continue
            }
            guard let action = item.action, item.title != "Command Palette…",
                  let target = NSApp.target(forAction: action, to: item.target, from: item) else { continue }
            if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { continue }
            result.append(Command(title: item.title, path: path.joined(separator: " › "), shortcut: shortcut(of: item), item: item))
        }
        return result
    }

    static func shortcut(of item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        var text = ""
        let flags = item.keyEquivalentModifierMask
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        switch item.keyEquivalent {
        case "\r": text += "↩"
        case "\u{8}", "\u{7f}": text += "⌫"
        default: text += item.keyEquivalent.uppercased()
        }
        return text
    }

    func show() {
        guard let panel = window else { return }
        targetWindow = NSApp.keyWindow ?? NSApp.mainWindow
        commands = Self.availableCommands()
        searchField.stringValue = ""
        filter()
        if let parent = targetWindow {
            panel.setFrameOrigin(NSPoint(x: parent.frame.midX - panel.frame.width / 2, y: parent.frame.maxY - panel.frame.height - 80))
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(searchField)
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    private func filter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespaces)
        if query.isEmpty {
            rows = commands
        } else {
            rows = commands.compactMap { command -> (Command, Int)? in
                guard let score = QuickOpenIndex.score(query, command.title)
                        ?? QuickOpenIndex.score(query, command.path + " " + command.title).map({ $0 / 3 }) else { return nil }
                return (command, score)
            }.sorted { $0.1 > $1.1 }.map(\.0)
        }
        tableView.reloadData()
        if !rows.isEmpty { tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !rows.isEmpty else { return true }
            let delta = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = max(0, min(rows.count - 1, tableView.selectedRow + delta))
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            runSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)):
            window?.orderOut(nil); return true
        default:
            return false
        }
    }

    @objc private func runSelected() {
        let index = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard rows.indices.contains(index), let action = rows[index].item.action else { return NSSound.beep() }
        let item = rows[index].item
        window?.orderOut(nil)
        targetWindow?.makeKeyAndOrderFront(nil)
        // Send through the document window's responder chain, exactly like choosing the menu item.
        DispatchQueue.main.async { NSApp.sendAction(action, to: item.target, from: item) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("CommandCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? QuickOpenCell ?? QuickOpenCell(identifier: id)
        let command = rows[row]
        let subtitle = command.shortcut.isEmpty ? command.path : "\(command.path)    \(command.shortcut)"
        cell.configure(title: command.title, subtitle: subtitle, image: NSImage(systemSymbolName: "command", accessibilityDescription: nil))
        return cell
    }
}
