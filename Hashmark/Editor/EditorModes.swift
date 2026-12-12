import AppKit
import HashmarkCore

// MARK: - Focus mode, typewriter scrolling, insets

extension MarkdownTextView {

    /// The block of non-blank lines around the selection.
    func paragraphBlock(around selection: NSRange) -> NSRange {
        let ns = string as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        func isBlank(_ range: NSRange) -> Bool {
            ns.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let location = min(selection.location, ns.length)
        let first = ns.lineRange(for: NSRange(location: location, length: 0))
        if isBlank(first) && selection.length == 0 { return first }
        var start = first.location
        while start > 0 {
            let previous = ns.lineRange(for: NSRange(location: start - 1, length: 0))
            if isBlank(previous) { break }
            start = previous.location
        }
        var end = NSMaxRange(ns.lineRange(for: NSRange(location: min(NSMaxRange(selection), ns.length), length: 0)))
        while end < ns.length {
            let next = ns.lineRange(for: NSRange(location: end, length: 0))
            if isBlank(next) { break }
            end = NSMaxRange(next)
        }
        return NSRange(location: start, length: end - start)
    }

    /// Dims text outside the current paragraph (display-only temporary attributes).
    func updateFocusDimming() {
        guard let layoutManager else { return }
        let length = (string as NSString).length
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: length))
        guard focusMode, length > 0 else { return }
        let block = paragraphBlock(around: selectedRange())
        let dim = NSColor.tertiaryLabelColor.withAlphaComponent(0.35)
        if block.location > 0 {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: dim, forCharacterRange: NSRange(location: 0, length: block.location))
        }
        if NSMaxRange(block) < length {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: dim,
                                                forCharacterRange: NSRange(location: NSMaxRange(block), length: length - NSMaxRange(block)))
        }
    }

    /// Margins: a readable column in Live mode, and half a screen of space above and
    /// below in typewriter mode so the first and last lines can be centered too.
    func updateTextInsets() {
        guard let scrollView = enclosingScrollView else { return }
        let visible = scrollView.contentSize
        var width: CGFloat = 16
        if let readableWidth { width = max(16, ((visible.width - readableWidth) / 2).rounded()) }
        let height: CGFloat = typewriterMode ? max(16, (visible.height / 2 - 24).rounded()) : 16
        let inset = NSSize(width: width, height: height)
        if textContainerInset != inset { textContainerInset = inset }
    }

    /// Typewriter scrolling: keeps the caret's line in the middle of the view.
    func scrollCaretToCenter() {
        guard typewriterMode, let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return }
        let length = (string as NSString).length
        let location = min(selectedRange().location, length)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: min(length, location + 1)))
        var rect: NSRect
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            rect = layoutManager.extraLineFragmentRect
        } else if layoutManager.numberOfGlyphs > 0 {
            let glyph = min(layoutManager.glyphIndexForCharacter(at: location), layoutManager.numberOfGlyphs - 1)
            rect = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            rect = .zero
        }
        _ = textContainer
        let y = rect.midY + textContainerOrigin.y - clip.bounds.height / 2
        let maxY = max(0, bounds.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: min(max(0, y), maxY)))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    // MARK: Live mode checkboxes

    /// The Live-mode task checkbox under `point` (view coordinates), if any.
    func liveCheckbox(at point: NSPoint) -> (line: Int, checked: Bool)? {
        guard let layoutManager = layoutManager as? LiveLayoutManager, let textContainer, let storage = textStorage,
              storage.length > 0 else { return nil }
        let containerPoint = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        for candidate in [index, index - 1, index + 1] where candidate >= 0 && candidate < storage.length {
            guard let decoration = storage.attribute(.mdrDecoration, at: candidate, effectiveRange: nil) as? LiveDecoration,
                  case .checkbox(let checked, let line) = decoration.kind,
                  let rect = layoutManager.decorationRect(atCharacter: candidate),
                  rect.insetBy(dx: -3, dy: 0).contains(containerPoint) else { continue }
            return (line, checked)
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        if let box = liveCheckbox(at: convert(event.locationInWindow, from: nil)) {
            host?.toggleTask(line: box.line, checked: !box.checked)
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: Smart paste and drop

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        if pasteSpecial(from: .general) { return }
        super.paste(sender)
    }

    // Gated on real-clipboard captures (spec 14.2) before release.
    static var markdownSnifferEnabled = true

    /// Handles files, images, links and spreadsheet ranges; false = paste as plain text.
    @discardableResult
    func pasteSpecial(from pasteboard: NSPasteboard) -> Bool {
        // Step 1: Files
        let files = MediaImporter.fileURLs(from: pasteboard)
        if !files.isEmpty, files.allSatisfy({ MediaImporter.kind(of: $0) != .other }) {
            insertFiles(files)
            return true
        }
        // Step 2: Image
        if files.isEmpty, let image = MediaImporter.imageData(from: pasteboard) {
            withDocumentDirectory { [weak self] directory in
                do {
                    let path = try MediaImporter.save(image.data, fileExtension: image.fileExtension, documentDirectory: directory)
                    self?.insertBlock(MediaImporter.imageMarkdown(path: path, alt: "image"), actionName: L10n.text("Paste Image"))
                } catch {
                    self?.presentError(error)
                }
            }
            return true
        }
        // Step 3: URL on selection
        let text = pasteboard.string(forType: .string)
        let selection = selectedRange()
        if selection.length > 0, let url = MediaImporter.linkURL(from: text) {
            let label = (string as NSString).substring(with: selection)
            if !label.contains("\n"), MediaImporter.linkURL(from: label) == nil {
                replace(selection, with: "[\(label)](\(url))", actionName: L10n.text("Paste Link"))
                setSelectedRange(NSRange(location: selection.location + (label as NSString).length + (url as NSString).length + 4, length: 0))
                return true
            }
        }
        // Step 4: Spreadsheet / CSV
        if let text, let rows = MediaImporter.spreadsheetRows(text) {
            insertBlock(MediaImporter.tableMarkdown(rows), actionName: L10n.text("Paste Table"))
            return true
        }
        // Steps 5-7. Nil means the plain text already wins, so the stock paste runs.
        guard let markdown = Self.markdownFromRichPasteboard(pasteboard, snifferEnabled: Self.markdownSnifferEnabled) else {
            return false
        }
        // Captured now: the clipboard may change before Undo. Plain text is preferred;
        // RTF/HTML-only pasteboards fall back to the attributed string's characters.
        let capturedPlainText = text ?? pasteboard.attributedStringPlainText()
        let beforeSelection = selectedRange()
        let markdownRange: NSRange
        if markdown.contains("\n") {
            markdownRange = insertBlock(markdown, actionName: L10n.text("Paste"))
        } else {
            replace(beforeSelection, with: markdown, actionName: L10n.text("Paste"))
            setSelectedRange(NSRange(location: beforeSelection.location + (markdown as NSString).length, length: 0))
            markdownRange = NSRange(location: beforeSelection.location, length: (markdown as NSString).length)
        }
        if let controller = host as? DocumentWindowController {
            controller.showConvertedPasteNote(pastedRange: markdownRange, plainText: capturedPlainText)
        }
        return true
    }

    /// Steps 5-8 of the paste arbitration (spec 5.2), shared with File ▸ New from Clipboard.
    /// Nil means "use the plain text as-is" (already Markdown, or nothing rich to convert).
    static func markdownFromRichPasteboard(_ pasteboard: NSPasteboard, snifferEnabled: Bool) -> String? {
        let text = pasteboard.string(forType: .string)
        // Step 5: plain text that looks like Markdown wins, unless the HTML has structure it lacks.
        if snifferEnabled, let text, MarkdownSniffer.looksLikeMarkdown(text) {
            if let html = pasteboard.string(forType: .html),
               MarkdownSniffer.htmlHasStructureMissingFromPlainText(html, text) {
                // Fall through to the HTML conversion.
            } else {
                return nil
            }
        }
        // Step 6: rich HTML.
        if let html = pasteboard.string(forType: .html), HTMLToMarkdown.isRich(html) {
            return HTMLToMarkdown.convert(html)
        }
        // Step 7: RTF, only when there is no HTML representation.
        if pasteboard.availableType(from: [.html]) == nil, let rtf = pasteboard.data(forType: .rtf),
           let converted = HTMLToMarkdown.convert(rtf: rtf),
           converted != text?.trimmingCharacters(in: .whitespacesAndNewlines) {
            return converted
        }
        return nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let native = super.draggingEntered(sender)
        if native.isEmpty, sender.draggingPasteboard.availableType(from: [.fileURL, .URL]) != nil { return .copy }
        return native
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let native = super.draggingUpdated(sender)
        if native.isEmpty, sender.draggingPasteboard.availableType(from: [.fileURL, .URL]) != nil { return .copy }
        return native
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let controller = host as? DocumentWindowController,
           controller.handleImportDrop(sender.draggingPasteboard, preview: false, insert: { files in
               let index = characterIndexForInsertion(at: convert(sender.draggingLocation, from: nil))
               window?.makeFirstResponder(self)
               setSelectedRange(NSRange(location: index, length: 0))
               insertFiles(files)
           }) { return true }
        return super.performDragOperation(sender)
    }

    /// Images/videos are copied next to the document, CSV files become tables,
    /// markdown files become relative links.
    func insertFiles(_ files: [URL]) {
        withDocumentDirectory { [weak self] directory in
            guard let self else { return }
            var blocks: [String] = []
            for file in files {
                do {
                    switch MediaImporter.kind(of: file) {
                    case .image, .video:
                        let path = try MediaImporter.place(file, documentDirectory: directory)
                        blocks.append(MediaImporter.imageMarkdown(path: path, alt: file.deletingPathExtension().lastPathComponent))
                    case .csv:
                        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                        guard (attributes[.size] as? Int ?? 0) <= 2 * 1024 * 1024 else { continue }
                        let text = try MarkdownDocument.decode(Data(contentsOf: file))
                        let rows = MediaImporter.parseCSV(text, separator: file.pathExtension.lowercased() == "tsv" ? "\t" : ",")
                        if !rows.isEmpty { blocks.append(MediaImporter.tableMarkdown(rows)) }
                    case .markdown:
                        let path = MediaImporter.linkPath(to: file, from: directory)
                        blocks.append(MediaImporter.linkMarkdown(path: path, title: file.deletingPathExtension().lastPathComponent))
                    case .other:
                        continue
                    }
                } catch {
                    self.presentError(error)
                    return
                }
            }
            guard !blocks.isEmpty else { return }
            let inline = files.allSatisfy { MediaImporter.kind(of: $0) == .markdown }
            if inline {
                self.insertBlock(blocks.joined(separator: " "), actionName: L10n.text("Insert Link"), asBlock: false)
            } else {
                self.insertBlock(blocks.joined(separator: "\n\n"), actionName: L10n.text("Insert"))
            }
        }
    }

    /// Inserts `text` at the selection; as a block it gets its own paragraph.
    /// The returned range is `text` itself, not the leading or trailing newlines added for padding.
    @discardableResult
    func insertBlock(_ text: String, actionName: String, asBlock: Bool = true) -> NSRange {
        let ns = string as NSString
        let selection = selectedRange()
        var leading = ""
        var insertion = text
        if asBlock {
            let before = selection.location > 0 ? ns.substring(with: NSRange(location: 0, length: selection.location)) : ""
            if !before.isEmpty && !before.hasSuffix("\n\n") { leading = before.hasSuffix("\n") ? "\n" : "\n\n" }
            insertion = leading + insertion
            let after = NSMaxRange(selection) < ns.length ? ns.substring(from: NSMaxRange(selection)) : ""
            if !insertion.hasSuffix("\n") { insertion += "\n" }
            if !after.isEmpty && !after.hasPrefix("\n") { insertion += "\n" }
        }
        replace(selection, with: insertion, actionName: actionName)
        let content = NSRange(location: selection.location + (leading as NSString).length, length: (text as NSString).length)
        setSelectedRange(NSRange(location: selection.location + (insertion as NSString).length, length: 0))
        return content
    }

    /// The document's folder, saving an untitled document first and, in the sandbox, asking for
    /// the folder when only the file was granted: images are saved beside the document.
    private func withDocumentDirectory(_ body: @escaping (URL) -> Void) {
        let withAccess: (URL) -> Void = { [weak self] directory in
            SandboxAccess.requestFolder(directory, for: self?.window) { granted in
                if granted { body(directory) } else { NSSound.beep() }
            }
        }
        if let directory = host?.documentDirectoryURL { return withAccess(directory) }
        host?.saveDocumentForMedia { [weak self] in
            if let directory = self?.host?.documentDirectoryURL { withAccess(directory) }
        }
    }
}
