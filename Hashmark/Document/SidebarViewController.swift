import AppKit
import HashmarkCore

/// Left sidebar with two tabs: the document outline (click to jump, drag to
/// reorder sections) and the files in the document's folder.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    enum Tab: Int { case outline = 0, files = 1 }

    var onSelectHeading: ((OutlineHeading) -> Void)?
    var onMoveSection: ((_ heading: OutlineHeading, _ before: OutlineHeading?) -> Void)?
    var onOpenFile: ((URL) -> Void)?
    /// Opens a search hit at its line.
    var onOpenHit: ((URL, Int) -> Void)?

    // Created with the view (not with the controller), so a window opens without paying for a hidden sidebar.
    private lazy var tabs = NSSegmentedControl(labels: [L10n.text("Outline"), L10n.text("Files")], trackingMode: .selectOne, target: nil, action: nil)
    private lazy var outlineView = NSOutlineView()
    private lazy var scrollView = NSScrollView()
    private lazy var emptyLabel = NSTextField(wrappingLabelWithString: "")
    private lazy var searchField = NSSearchField()
    private var searchResults: [SearchHitItem] = []
    private var searchGeneration = 0
    private let searchQueue = DispatchQueue(label: "Sidebar.search", qos: .userInitiated)
    private var query: String { isViewLoaded ? searchField.stringValue.trimmingCharacters(in: .whitespaces) : "" }

    /// What the outline view is showing. The data source only ever reads this snapshot,
    /// which changes together with `reloadData()` (never in between).
    private enum Shown { case headings([HeadingItem]), files, search([SearchHitItem]) }
    private var shown: Shown = .headings([])

    private(set) var headings: [OutlineHeading] = []
    private var headingItems: [HeadingItem] = []
    private var rootFolder: FileItem?
    private var documentURL: URL?

    static let headingDragType = NSPasteboard.PasteboardType("com.toddw.Hashmark.heading")
    static let maxFilesPerFolder = 1_000

    var tab: Tab {
        get { Tab(rawValue: tabs.selectedSegment) ?? .outline }
        set {
            tabs.selectedSegment = newValue.rawValue
            UserDefaults.standard.set(newValue.rawValue, forKey: "SidebarTab")
            if isViewLoaded {
                outlineView.setAccessibilityLabel(newValue == .files ? L10n.text("Files") : L10n.text("Headings"))
            }
            reload()
        }
    }

    override func loadView() {
        let container = NSView()
        tabs.target = self
        tabs.action = #selector(tabChanged(_:))
        tabs.segmentStyle = .automatic
        tabs.selectedSegment = UserDefaults.standard.integer(forKey: "SidebarTab") == 1 ? 1 : 0
        tabs.setAccessibilityIdentifier("sidebarTabs")
        tabs.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .default
        outlineView.floatsGroupRows = false
        outlineView.indentationPerLevel = 12
        outlineView.autoresizesOutlineColumn = false
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked(_:))
        outlineView.registerForDraggedTypes([Self.headingDragType])
        outlineView.setDraggingSourceOperationMask(.move, forLocal: true)
        outlineView.draggingDestinationFeedbackStyle = .gap
        outlineView.setAccessibilityIdentifier("sidebarList")
        // "Outline" repeats the list's role, which the accessibility audit rejects.
        outlineView.setAccessibilityLabel(tabs.selectedSegment == 1 ? L10n.text("Files") : L10n.text("Headings"))

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        searchField.placeholderString = L10n.text("Filter")
        searchField.controlSize = .small
        searchField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        searchField.delegate = self
        searchField.sendsSearchStringImmediately = true
        searchField.setAccessibilityIdentifier("sidebarSearch")
        searchField.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(tabs)
        container.addSubview(searchField)
        container.addSubview(scrollView)
        container.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 8),
            tabs.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            tabs.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 8),
            searchField.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 8),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            emptyLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
        ])
        view = container
        reload()
    }

    @objc private func tabChanged(_ sender: NSSegmentedControl) {
        tab = Tab(rawValue: sender.selectedSegment) ?? .outline
        outlineView.setAccessibilityLabel(tab == .files ? L10n.text("Files") : L10n.text("Headings"))
        search()
    }

    // MARK: Data

    func update(headings: [OutlineHeading]) {
        guard headings != self.headings else { return }
        self.headings = headings
        let minLevel = headings.map(\.level).min() ?? 1
        headingItems = headings.map { HeadingItem(heading: $0, depth: $0.level - minLevel) }
        if isViewLoaded, tab == .outline { reload() }
    }

    func setDocumentURL(_ url: URL?) {
        guard url?.standardizedFileURL != documentURL?.standardizedFileURL else { return }
        documentURL = url?.standardizedFileURL
        rootFolder = documentURL.map { FileItem(url: $0.deletingLastPathComponent(), isDirectory: true) }
        if isViewLoaded, tab == .files { reload() }
    }

    func refreshFiles() {
        rootFolder?.invalidate()
        if isViewLoaded, tab == .files { reload() }
    }

    // MARK: Search

    /// For tests and the Files menu: sets the search text and runs the search.
    func setSearchText(_ text: String) {
        searchField.stringValue = text
        search()
    }

    var searchResultCount: Int { searchResults.count }

    func controlTextDidChange(_ obj: Notification) { search() }

    /// Outline: filters headings. Files: searches names and contents of the folder's markdown files.
    private func search() {
        searchGeneration += 1
        let generation = searchGeneration
        guard tab == .files, !query.isEmpty, let root = rootFolder?.url else {
            searchResults = []
            reload()
            return
        }
        let query = self.query
        searchQueue.async { [weak self] in
            let files = QuickOpenIndex.markdownFiles(in: [root])
            var results = files.filter { $0.lastPathComponent.range(of: query, options: .caseInsensitive) != nil }
                .prefix(50).map { SearchHitItem(url: $0, line: nil, title: $0.lastPathComponent) }
            if query.count >= 2 {
                results += QuickOpenIndex.search(query, in: files, limit: 100)
                    .map { SearchHitItem(url: $0.url, line: $0.line, title: $0.snippet) }
            }
            DispatchQueue.main.async {
                guard let self, self.searchGeneration == generation else { return }
                self.searchResults = results
                self.reload()
            }
        }
    }

    private var visibleHeadings: [HeadingItem] {
        guard !query.isEmpty else { return headingItems }
        return headingItems.filter { $0.heading.title.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    private var isShowingSearch: Bool { tab == .files && !query.isEmpty }

    private func reload() {
        if isShowingSearch { shown = .search(searchResults) }
        else if tab == .outline { shown = .headings(visibleHeadings) }
        else { shown = .files }
        outlineView.reloadData()
        searchField.placeholderString = tab == .outline ? L10n.text("Filter headings") : L10n.text("Search files")
        if isShowingSearch {
            emptyLabel.stringValue = searchResults.isEmpty ? L10n.text("No matches.") : ""
            emptyLabel.isHidden = emptyLabel.stringValue.isEmpty
            return
        }
        switch tab {
        case .outline:
            emptyLabel.stringValue = headingItems.isEmpty ? L10n.text("Headings in the document appear here.")
                : (visibleHeadings.isEmpty ? L10n.text("No matching headings.") : "")
        case .files:
            if rootFolder == nil {
                emptyLabel.stringValue = L10n.text("Save the document to see the files in its folder.")
            } else {
                emptyLabel.stringValue = (rootFolder?.children.isEmpty ?? true) ? L10n.text("No Markdown files in this folder.") : ""
            }
        }
        emptyLabel.isHidden = emptyLabel.stringValue.isEmpty
    }

    /// Highlights the heading whose section contains `line` (without navigating).
    func highlightHeading(containingLine line: Int) {
        guard isViewLoaded, case .headings(let items) = shown, items.count == headingItems.count else { return }
        guard let index = headingItems.lastIndex(where: { $0.heading.line <= line }) else {
            outlineView.deselectAll(nil)
            return
        }
        if outlineView.selectedRow != index {
            outlineView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            outlineView.scrollRowToVisible(index)
        }
    }

    @objc private func rowClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let item = outlineView.item(atRow: row) else { return }
        if let heading = item as? HeadingItem {
            onSelectHeading?(heading.heading)
        } else if let hit = item as? SearchHitItem {
            if let line = hit.line { onOpenHit?(hit.url, line) } else { onOpenFile?(hit.url) }
        } else if let file = item as? FileItem {
            if file.isDirectory {
                if outlineView.isItemExpanded(file) { outlineView.collapseItem(file) } else { outlineView.expandItem(file) }
            } else {
                onOpenFile?(file.url)
            }
        }
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        switch shown {
        case .search(let results): return item == nil ? results.count : 0
        case .headings(let items): return item == nil ? items.count : 0
        case .files:
            if let folder = item as? FileItem { return folder.children.count }
            return item == nil ? (rootFolder?.children.count ?? 0) : 0
        }
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        switch shown {
        case .search(let results): return results[index]
        case .headings(let items): return items[index]
        case .files: return ((item as? FileItem) ?? rootFolder!).children[index]
        }
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileItem)?.isDirectory ?? false
    }

    // MARK: NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = (outlineView.makeView(withIdentifier: SidebarCell.identifier, owner: self) as? SidebarCell) ?? SidebarCell()
        if let heading = item as? HeadingItem {
            cell.configure(title: heading.heading.title.isEmpty ? L10n.text("Untitled") : heading.heading.title,
                           image: nil, indent: CGFloat(heading.depth) * 12,
                           bold: heading.depth == 0, secondary: false)
            cell.toolTip = L10n.position("Line %lld", heading.heading.line)
        } else if let hit = item as? SearchHitItem {
            let symbol = hit.line == nil ? "doc.text" : "text.magnifyingglass"
            cell.configure(title: hit.title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: hit.line == nil ? L10n.text("Document") : L10n.text("Search result")),
                           indent: 0, bold: false, secondary: false)
            cell.toolTip = hit.line.map { L10n.position("%@, line %lld", hit.url.lastPathComponent, $0) } ?? hit.url.path
        } else if let file = item as? FileItem {
            let icon = NSWorkspace.shared.icon(forFile: file.url.path)
            icon.size = NSSize(width: 16, height: 16)
            // A file icon's name is the extension ("md"), which the audit rejects as not a word.
            icon.accessibilityDescription = file.url.pathExtension.isEmpty ? L10n.text("Document") : L10n.format("%@ file", file.url.pathExtension)
            let isCurrent = file.url.standardizedFileURL == documentURL
            cell.configure(title: file.url.lastPathComponent, image: icon, indent: 0, bold: isCurrent, secondary: false)
            cell.toolTip = file.url.path
        }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }

    // MARK: Drag to reorder sections

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard tab == .outline, query.isEmpty, let heading = item as? HeadingItem,
              let index = headingItems.firstIndex(where: { $0 === heading }) else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(String(index), forType: Self.headingDragType)
        return pasteboardItem
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard tab == .outline, query.isEmpty, info.draggingSource as? NSOutlineView === outlineView,
              let sourceIndex = draggedIndex(info) else { return [] }
        // Only "between rows" drops at the top level.
        guard item == nil else {
            if let target = item as? HeadingItem, let targetIndex = headingItems.firstIndex(where: { $0 === target }) {
                outlineView.setDropItem(nil, dropChildIndex: targetIndex)
                return isValidDrop(from: sourceIndex, to: targetIndex) ? .move : []
            }
            return []
        }
        guard index != NSOutlineViewDropOnItemIndex else { return [] }
        return isValidDrop(from: sourceIndex, to: index) ? .move : []
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let sourceIndex = draggedIndex(info), isValidDrop(from: sourceIndex, to: index) else { return false }
        let target = index < headingItems.count ? headingItems[index].heading : nil
        onMoveSection?(headingItems[sourceIndex].heading, target)
        return true
    }

    private func draggedIndex(_ info: NSDraggingInfo) -> Int? {
        guard let string = info.draggingPasteboard.string(forType: Self.headingDragType),
              let index = Int(string), headingItems.indices.contains(index) else { return nil }
        return index
    }

    /// A section can't be dropped inside itself.
    private func isValidDrop(from source: Int, to destination: Int) -> Bool {
        let heading = headingItems[source].heading
        var end = source + 1
        while end < headingItems.count, headingItems[end].heading.level > heading.level { end += 1 }
        return destination < source || destination > end
    }
}

// MARK: - Items

final class HeadingItem {
    let heading: OutlineHeading
    let depth: Int
    init(heading: OutlineHeading, depth: Int) {
        self.heading = heading
        self.depth = depth
    }
}

final class SearchHitItem {
    let url: URL
    let line: Int?
    let title: String
    init(url: URL, line: Int?, title: String) {
        self.url = url
        self.line = line
        self.title = title
    }
}

final class FileItem {
    let url: URL
    let isDirectory: Bool
    private var cachedChildren: [FileItem]?

    init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }

    func invalidate() {
        cachedChildren = nil
    }

    /// Markdown files and folders (hidden items and common dependency folders are skipped).
    var children: [FileItem] {
        if let cachedChildren { return cachedChildren }
        guard isDirectory else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? []
        var items: [FileItem] = []
        for child in urls.prefix(SidebarViewController.maxFilesPerFolder * 4) {
            let values = try? child.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true, values?.isPackage != true {
                if QuickOpenIndex.skippedFolders.contains(child.lastPathComponent) { continue }
                items.append(FileItem(url: child, isDirectory: true))
            } else if MediaImporter.markdownExtensions.contains(child.pathExtension.lowercased()) {
                items.append(FileItem(url: child, isDirectory: false))
            }
            if items.count >= SidebarViewController.maxFilesPerFolder { break }
        }
        items.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory } // folders first
            return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
        }
        cachedChildren = items
        return items
    }
}

private final class SidebarCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SidebarCell")
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var leading: NSLayoutConstraint!
    private var iconWidth: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        addSubview(label)
        textField = label
        imageView = icon
        leading = icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2)
        iconWidth = icon.widthAnchor.constraint(equalToConstant: 16)
        NSLayoutConstraint.activate([
            leading, iconWidth,
            icon.heightAnchor.constraint(equalToConstant: 16),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, image: NSImage?, indent: CGFloat, bold: Bool, secondary: Bool) {
        label.stringValue = title
        label.font = bold ? .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold) : .systemFont(ofSize: NSFont.systemFontSize)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        // The row's spoken name. An image-only row otherwise has no human-readable label.
        setAccessibilityLabel(title)
        icon.image = image
        iconWidth.constant = image == nil ? 0 : 16
        leading.constant = 2 + indent
    }
}
