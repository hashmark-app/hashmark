#if DEBUG
import AppKit
import HashmarkCore
import WebKit

/// In-process verification of live reload (Debug builds only), independent of XCTest:
///
///     HASHMARK_SELFTEST=live-reload HASHMARK_SELFTEST_OUT=/tmp/out Hashmark.app/Contents/MacOS/Hashmark
///
/// Opens a real document window, changes its file from another thread the way
/// other programs do (append, in-place rewrite, atomic rename, delete + recreate,
/// and with unsaved local edits), and checks the editor, cursor, scroll position,
/// preview highlight and conflict handling. Prints one line per check and exits 0
/// only if everything passed. Latency = time from the write to the editor showing
/// the new text, and to the preview showing it highlighted.
enum LiveReloadSelfTest {
    private static var failures = 0
    private static var output: URL!
    private static var results: [[String: Any]] = []

    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard env["HASHMARK_SELFTEST"] == "live-reload" else { return }
        let out = URL(fileURLWithPath: env["HASHMARK_SELFTEST_OUT"] ?? NSTemporaryDirectory())
        // Started from a run-loop timer, not a main-queue block: while spinning the run loop
        // below, GCD must still be able to run main-queue work (renders, open callbacks).
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
            let failed = runAll(output: out)
            print(failed == 0 ? "SELFTEST OK" : "SELFTEST FAILED (\(failed))")
            fflush(stdout)
            exit(failed == 0 ? 0 : 1)
        }
    }

    /// Runs every scenario; returns the number of failed checks (also used by XCTest).
    @discardableResult
    static func runAll(output out: URL) -> Int {
        failures = 0
        results = []
        output = out
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        run()
        let summary = ["failures": failures, "results": results] as [String: Any]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: output.appendingPathComponent("live-reload-results.json"))
        }
        return failures
    }

    // MARK: Helpers

    @discardableResult
    private static func spin(until condition: () -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
        return condition()
    }

    /// When a scenario's final write started (for writes preceded by a deliberate pause).
    private static var writeMark: TimeInterval?

    private static func spin(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { RunLoop.current.run(mode: .default, before: deadline) }
    }

    private static func check(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if !condition { failures += 1 }
        print("SELFTEST \(condition ? "PASS" : "FAIL") \(name)\(condition ? "" : " — " + detail())")
        fflush(stdout)
    }

    /// Runs `write` on another thread (like another program) and returns when it was done.
    private static func externally(_ write: @escaping () throws -> Void) -> TimeInterval {
        var started: TimeInterval = 0
        var done = false
        DispatchQueue.global(qos: .userInitiated).async {
            started = Date().timeIntervalSince1970
            do { try write() } catch { print("SELFTEST write error: \(error)") }
            done = true
        }
        spin(until: { done }, timeout: 5)
        return started
    }

    private static func lines(_ count: Int, from start: Int = 1) -> String {
        (start..<(start + count)).map { i in
            i % 10 == 1 ? "## Section \(i)\n\nParagraph \(i) with **bold** text." : "Line \(i) of the document, long enough to wrap a little in a narrow window."
        }.joined(separator: "\n\n") + "\n"
    }

    // MARK: Scenarios

    private static func run() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hashmark-live-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Live.md")
        var disk = "# Live reload\n\n" + lines(60)
        try? disk.write(to: url, atomically: false, encoding: .utf8)

        ViewMode.stored = .split
        var opened: MarkdownDocument?
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, _ in
            opened = document as? MarkdownDocument
        }
        guard spin(until: { opened?.mainController?.preview.hasShownContent == true }, timeout: 10),
              let document = opened, let controller = document.mainController else {
            check(false, "open document")
            return
        }
        controller.window?.setContentSize(NSSize(width: 1200, height: 800))
        // Scenarios 1 to 6 check the highlight, so they run with motion whatever this Mac's
        // Reduce Motion setting is (GitHub's macOS runners turn it on); 7 checks Reduce Motion.
        controller.liveReload.reduceMotionOverride = false
        let textView = controller.textView
        var events: [LiveReloadController.Event] = []
        var flashes: [(at: TimeInterval, lines: ClosedRange<Int>)] = []
        controller.liveReload.onEvent = { events.append($0) }
        controller.preview.onFlash = { flashes.append((Date().timeIntervalSince1970, $0)) }
        spin(for: 0.6)

        func measure(_ name: String, expect expected: String, write: @escaping () throws -> Void,
                     snapshot: String? = nil, file: URL = url) {
            events.removeAll()
            flashes.removeAll()
            let before = textView.selectedRange()
            writeMark = nil
            let started = externally(write)
            let t0 = writeMark ?? started
            let applied = spin(until: { !events.isEmpty && textView.string == expected }, timeout: 3)
            let flashed = spin(until: { !flashes.isEmpty }, timeout: 3)
            let editorMS = (events.first.map { $0.appliedAt - t0 } ?? .nan) * 1000
            let previewMS = (flashes.first.map { $0.at - t0 } ?? .nan) * 1000
            check(applied, "\(name): editor shows the new text", "editor has \((textView.string as NSString).length) chars")
            check(flashed, "\(name): preview re-rendered with highlight")
            check(!document.isDocumentEdited, "\(name): document stays clean")
            // HASHMARK_NO_LATENCY_BARS=1 (CI's shared VMs): the times are printed, not held to the bar.
            if ProcessInfo.processInfo.environment["HASHMARK_NO_LATENCY_BARS"] == "1" {
                check(!editorMS.isNaN && !previewMS.isNaN, "\(name): reloaded (time not checked)",
                      String(format: "editor %.1f ms, preview %.1f ms", editorMS, previewMS))
            } else {
                check(editorMS < 150 && previewMS < 150, "\(name): reloaded within 150 ms",
                      String(format: "editor %.1f ms, preview %.1f ms", editorMS, previewMS))
            }
            print(String(format: "SELFTEST LATENCY %@ editor=%.1fms preview=%.1fms", name, editorMS, previewMS))
            // A latency that was never measured is null: JSON has no NaN (writing one throws).
            results.append(["scenario": name, "editorMs": editorMS.isNaN ? NSNull() : editorMS,
                            "previewMs": previewMS.isNaN ? NSNull() : previewMS, "cursorBefore": before.location,
                            "cursorAfter": textView.selectedRange().location])
            if let snapshot {
                spin(for: 0.25) // mid-fade
                let highlighted = (evaluate(controller, "return document.querySelectorAll('.mdr-changed').length;") as? Int) ?? 0
                check(highlighted > 0, "\(name): changed blocks highlighted in the preview")
                saveSnapshot(controller, name: snapshot)
            }
            spin(for: 1.7) // let the highlight finish
        }

        // 1. An agent appends to the end of the file.
        textView.setSelectedRange(NSRange(location: 20, length: 0))
        let appended = "\n## Appended by an agent\n\nThis paragraph was **appended** while the file was open.\n"
        disk += appended
        measure("append", expect: disk, write: {
            let handle = try FileHandle(forWritingTo: url)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(appended.utf8))
            try handle.close()
        })
        check(textView.selectedRange().location == 20, "append: cursor unchanged", "\(textView.selectedRange())")

        // 1b. A change that's on screen: the highlight is visible in the editor and the preview.
        controller.reveal(line: 1, focusEditor: true)
        spin(for: 0.3)
        disk = disk.replacingOccurrences(of: "Line 3 of the document, long enough to wrap a little in a narrow window.",
                                         with: "Line 3 was just **edited by another app** — watch it glow, then fade.")
        let visible = disk
        measure("visible edit", expect: disk, write: { try Data(visible.utf8).write(to: url) },
                snapshot: "live-reload-highlight")

        // 2. In-place rewrite of a block above the visible area: cursor and scroll stay on the same text.
        let ns = disk as NSString
        let target = ns.range(of: "Line 40 of the document")
        textView.setSelectedRange(NSRange(location: target.location + 5, length: 0))
        textView.scrollRangeToVisible(target)
        controller.reveal(line: TaskListEditor.lineNumber(atUTF16Offset: target.location, in: ns), focusEditor: true)
        textView.setSelectedRange(NSRange(location: target.location + 5, length: 0))
        spin(for: 0.3)
        let anchorBefore = controller.topVisibleAnchor().map { ns.substring(with: NSRange(location: $0.character, length: 20)) }
        let caretTextBefore = ns.substring(with: NSRange(location: textView.selectedRange().location, length: 12))
        let previewTop = "for (const n of document.querySelectorAll('#mdr-content [data-line]')) { if (n.getBoundingClientRect().top >= -1) return n.textContent.slice(0, 40); } return '';"
        let previewTopBefore = evaluate(controller, previewTop) as? String
        disk = disk.replacingOccurrences(of: "Paragraph 11 with **bold** text.",
                                         with: "Paragraph 11 was **rewritten** by vim.\n\nWith an extra paragraph.\n\nAnd another.")
        let rewritten = disk
        measure("rewrite", expect: disk, write: { try Data(rewritten.utf8).write(to: url) })
        let ns2 = textView.string as NSString
        let anchorAfter = controller.topVisibleAnchor().map { ns2.substring(with: NSRange(location: $0.character, length: 20)) }
        let caretTextAfter = ns2.substring(with: NSRange(location: textView.selectedRange().location, length: 12))
        check(caretTextAfter == caretTextBefore, "rewrite: cursor stays on the same text", "\(caretTextBefore) → \(caretTextAfter)")
        check(anchorAfter == anchorBefore, "rewrite: scroll keeps the same text at the top",
              "\(anchorBefore ?? "nil") → \(anchorAfter ?? "nil")")
        let previewTopAfter = evaluate(controller, previewTop) as? String
        check(previewTopAfter == previewTopBefore, "rewrite: preview keeps the same block at the top",
              "\(previewTopBefore ?? "nil") → \(previewTopAfter ?? "nil")")

        // 3. Atomic save: write a temporary file and rename it over the document (vim, VS Code, most tools).
        disk = disk.replacingOccurrences(of: "Line 30 of the document", with: "Line 30 (saved atomically) of the document")
        let atomic = disk
        measure("atomic rename", expect: disk, write: {
            let temp = dir.appendingPathComponent(".Live.md.swp")
            try Data(atomic.utf8).write(to: temp)
            guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
        })

        // 4. Delete, then recreate a moment later (some tools and `git checkout`).
        disk = "# Recreated\n\n" + lines(20, from: 100)
        let recreated = disk
        measure("delete + recreate", expect: disk, write: {
            try FileManager.default.removeItem(at: url)
            usleep(80_000) // the file is gone for a moment
            writeMark = Date().timeIntervalSince1970
            try Data(recreated.utf8).write(to: url)
        })

        // 5. Conflict: unsaved local edits + a change on disk → keep mine.
        // Without real input events AppKit never closes undo groups, so each user action
        // (and each reload) is wrapped in its own group, exactly as one event would be.
        let undo = document.undoManager!
        undo.groupsByEvent = false
        func asEvent(_ body: () -> Void) {
            undo.beginUndoGrouping()
            body()
            undo.endUndoGrouping()
        }
        var asked = 0
        controller.liveReload.conflictResolver = { _ in asked += 1; return .keepMine }
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        asEvent { textView.insertText("Local unsaved edit.\n", replacementRange: textView.selectedRange()) }
        let local = textView.string
        check(spin(until: { document.isDocumentEdited }, timeout: 1), "conflict: local edit makes the document edited")
        events.removeAll()
        asEvent {
            _ = externally { try Data((recreated + "Remote change.\n").utf8).write(to: url) }
            spin(until: { asked > 0 }, timeout: 3)
            spin(for: 0.2)
        }
        check(asked == 1, "conflict: asked once", "asked \(asked)")
        check(textView.string == local, "conflict (keep mine): local edits kept, nothing overwritten")
        var saveError: Error?? = .none
        document.save(to: url, ofType: document.fileType!, for: .saveOperation) { saveError = .some($0) }
        spin(until: { saveError != nil }, timeout: 5)
        let onDisk = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(saveError??.localizedDescription == nil && onDisk == local, "conflict (keep mine): saving writes my version without a second prompt",
              String(describing: saveError))
        spin(for: 0.4)

        // 6. Conflict → use the version on disk (undoable).
        controller.liveReload.conflictResolver = { _ in asked += 1; return .useDisk }
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        asEvent { textView.insertText("Another local edit. ", replacementRange: textView.selectedRange()) }
        let mine = textView.string
        let theirs = local.replacingOccurrences(of: "Local unsaved edit.", with: "Their edit wins.")
        events.removeAll()
        asEvent {
            _ = externally { try Data(theirs.utf8).write(to: url) }
            spin(until: { textView.string == theirs }, timeout: 3)
        }
        check(textView.string == theirs, "conflict (use disk): disk version shown")
        check(spin(until: { !document.isDocumentEdited }, timeout: 1), "conflict (use disk): document matches disk (clean)")
        undo.undo()
        check(textView.string == mine, "conflict (use disk): Undo brings my edits back")
        check(spin(until: { document.isDocumentEdited }, timeout: 1), "conflict (use disk): after Undo my edits are unsaved again")
        controller.liveReload.conflictResolver = nil
        undo.redo()
        check(textView.string == theirs && spin(until: { !document.isDocumentEdited }, timeout: 1),
              "conflict (use disk): Redo returns to the disk version, clean")
        spin(for: 0.3)

        // 7. Reduce Motion: the content updates instantly, with no highlight.
        controller.liveReload.reduceMotionOverride = true
        flashes.removeAll()
        events.removeAll()
        let calm = theirs + "Calm change.\n"
        // A plain reload clears undo history, so it must not run inside an open undo group.
        _ = externally { try Data(calm.utf8).write(to: url) }
        spin(until: { textView.string == calm }, timeout: 3)
        spin(for: 0.4)
        check(textView.string == calm, "reduce motion: content updated")
        check(flashes.isEmpty, "reduce motion: no preview highlight")
        let length = (textView.string as NSString).length
        var tinted = false
        var index = 0
        while index < length, let layoutManager = textView.layoutManager {
            var effective = NSRange(location: 0, length: 0)
            if layoutManager.temporaryAttribute(.backgroundColor, atCharacterIndex: index, effectiveRange: &effective) != nil {
                tinted = true
                break
            }
            index = max(index + 1, NSMaxRange(effective))
        }
        check(!tinted, "reduce motion: no editor highlight")
        controller.liveReload.reduceMotionOverride = nil

        undo.groupsByEvent = true
        document.updateChangeCount(.changeCleared)
        document.close()
    }

    // MARK: Snapshot

    private static func evaluate(_ controller: DocumentWindowController, _ script: String) -> Any? {
        var result: Result<Any, Error>?
        controller.preview.evaluateInBridgeWorld(script) { result = $0 }
        spin(until: { result != nil })
        return try? result?.get()
    }

    private static func saveSnapshot(_ controller: DocumentWindowController, name: String) {
        guard let content = controller.window?.contentView,
              let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return }
        content.cacheDisplay(in: content.bounds, to: rep)
        let webView = controller.preview.webView
        var image: NSImage?
        webView.takeSnapshot(with: nil) { snapshot, _ in image = snapshot }
        spin(until: { image != nil })
        if let image {
            let frame = webView.convert(webView.bounds, to: content)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let target = content.isFlipped ? NSRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height) : frame
            image.draw(in: target)
            NSGraphicsContext.restoreGraphicsState()
        }
        let url = output.appendingPathComponent(name + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("SELFTEST SNAPSHOT \(url.path)")
    }
}
#endif
