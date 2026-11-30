#if HASHMARK_AUDIT
import AppKit
import HashmarkCore
import PDFKit
import WebKit

/// Experience audit for very large documents (docs/perf-audit.md). Compiled only into audit
/// builds (`SWIFT_ACTIVE_COMPILATION_CONDITIONS=HASHMARK_AUDIT`), never into shipping builds.
///
///   HASHMARK_AUDIT=<out dir> MDR_OPEN_FILE=<file with AUDITSTART/AUDITMIDDLE/AUDITEND> Hashmark
///
/// 1. From the moment the window exists, scrolls editor and preview from top to bottom in
///    ~4 s (fast scrolling right after opening) and saves a snapshot of both every step,
///    with what was visible: unstyled editor text, a blank preview, document height, word count.
/// 2. Once everything has loaded, scrolls fast again (steady state).
/// 3. Checks Find, word count, Export HTML, Export PDF, Print (to PDF) and the editor's
///    accessibility value on the whole document, then writes results.json and exits.
/// VoiceOver's view of the preview is checked from outside by scripts/audit-ax.swift.
enum PerfAudit {
    static var outDir: URL?
    static var results: [String: Any] = [:]
    static var frames: [[String: Any]] = []
    static let start = CFAbsoluteTimeGetCurrent()
    static func now() -> Double { (CFAbsoluteTimeGetCurrent() - start) * 1000 }

    static var activity: NSObjectProtocol?
    static let printTimeout = Double(ProcessInfo.processInfo.environment["HASHMARK_AUDIT_PRINT_TIMEOUT"] ?? "") ?? 300
    /// HASHMARK_AUDIT_NO_CV=1: the same run with content-visibility turned off in the page
    /// (a style override added by the audit only), to compare.
    static let noContentVisibility = ProcessInfo.processInfo.environment["HASHMARK_AUDIT_NO_CV"] == "1"

    static func runIfRequested() {
        guard let path = ProcessInfo.processInfo.environment["HASHMARK_AUDIT"] else { return }
        outDir = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: outDir!, withIntermediateDirectories: true)
        // Keep timers accurate (no App Nap) and the window frontmost, as for a user looking at it.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "audit")
        NSApp.activate(ignoringOtherApps: true)
        results["contentVisibilityOverriddenOff"] = noContentVisibility
        waitForWindow()
    }

    /// Calls `body` with a completion; if it hasn't completed after `seconds`, records a timeout and goes on.
    static func withTimeout(_ seconds: Double, _ label: String, _ body: (@escaping () -> Void) -> Void, then next: @escaping () -> Void) {
        var done = false
        let finish = { if !done { done = true; next() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if !done { results[label + ".timedOutAfterSeconds"] = seconds; log("\(label) timed out"); finish() }
        }
        body { DispatchQueue.main.async { finish() } }
    }

    private static var injectedOverride = false
    private static func injectOverrideIfNeeded(_ c: DocumentWindowController) {
        guard noContentVisibility, !injectedOverride, c.isPreviewLoaded else { return }
        injectedOverride = true
        c.preview.evaluateInBridgeWorld("""
        const s = document.createElement('style');
        s.textContent = '#mdr-content.mdr-large > * { content-visibility: visible !important; }';
        document.head.appendChild(s); return 1;
        """) { _ in }
    }

    static func log(_ s: String) { print("AUDIT " + s); fflush(stdout) }

    private static func controller() -> DocumentWindowController? {
        NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
            .first { !$0.textView.string.isEmpty }
    }

    /// HASHMARK_AUDIT_MODE=find-rerender: after loading, Find in the preview, then time one re-render.
    private static func findThenRerender(_ c: DocumentWindowController) {
        waitUntilLoaded(c, deadline: Date().addingTimeInterval(300)) {
            let skipFind = ProcessInfo.processInfo.environment["HASHMARK_AUDIT_FIND"] == "0"
            var words = skipFind ? [] : ["AUDITSTART", "AUDITMIDDLE", "AUDITEND", "AUDITEND"]
            var finds: [[String: Any]] = []
            func nextFind() {
                guard !words.isEmpty else { results["finds"] = finds; return rerender() }
                let word = words.removeFirst()
                let t0 = now()
                c.preview.webView.find(word, configuration: WKFindConfiguration()) { result in
                    finds.append(["word": word, "found": result.matchFound, "ms": now() - t0])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { nextFind() }
                }
            }
            func rerender() {
                let t1 = now()
                c.flushRender {
                    results["rerenderAfterFindMs"] = now() - t1
                    log("re-render after find done")
                    finish()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { nextFind() }
        }
    }

    private static func waitForWindow() {
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "find-rerender" {
            return findThenRerender(c)
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "preview-find" {
            return waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) {
                withTimeout(120, "previewFindEnd", { done in previewMenuFind(c, done: done) }, then: { finish() })
            }
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "window-png" {
            return windowPictures(c)
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "math" {
            return waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) { mathCheck(c) }
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "print" {
            return waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) { printCheck(c) { finish() } }
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "export-pdf" {
            return waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) {
                withTimeout(printTimeout, "exportPDF", { done in
                    let pdfURL = outDir!.appendingPathComponent("export.pdf")
                    // HASHMARK_AUDIT_PDF_PAGES=first-last: only those pages.
                    if let range = ProcessInfo.processInfo.environment["HASHMARK_AUDIT_PDF_PAGES"]?.split(separator: "-").compactMap({ Int($0) }),
                       range.count == 2, let info = c.markdownDocument?.printInfo {
                        info.dictionary()[NSPrintInfo.AttributeKey.firstPage] = range[0]
                        info.dictionary()[NSPrintInfo.AttributeKey.lastPage] = range[1]
                        info.dictionary()[NSPrintInfo.AttributeKey.allPages] = false
                    }
                    let t0 = now()
                    // What the user sees meanwhile: the progress bar in the status bar, every 0.5 s.
                    var samples: [[String: Any]] = []
                    var exporting = true
                    func sample() {
                        guard exporting else { return }
                        let strip = findView(in: c.window?.contentView) { $0.accessibilityIdentifier() == "exportProgress" }
                        let bar = strip.flatMap { findView(in: $0) { $0 is NSProgressIndicator } } as? NSProgressIndicator
                        samples.append(["s": ((now() - t0) / 100).rounded() / 10, "shown": strip != nil && strip?.isHiddenOrHasHiddenAncestor == false,
                                        "fraction": ((bar?.doubleValue ?? -1) * 100).rounded() / 100])
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sample() }
                    }
                    sample()
                    c.exportPDF(to: pdfURL) { ok in
                        exporting = false
                        let leftShown = findView(in: c.window?.contentView) { $0.accessibilityIdentifier() == "exportProgress" } != nil
                        var summary = pdfSummary(pdfURL, ok: ok, ms: now() - t0)
                        summary["progressSamples"] = samples
                        summary["progressStillShownAfter"] = leftShown
                        results["exportPDF"] = summary
                        log(String(format: "export PDF done in %.1f s", (now() - t0) / 1000)); done()
                    }
                }, then: { finish() })
            }
        }
        if let c = controller(), c.window?.isVisible == true, ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MODE"] == "editor-find" {
            return waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) {
                editorFind(c, words: ["AUDITSTART", "AUDITMIDDLE", "AUDITEND", "AUDITMIDDLE"], results: [:]) { find in
                    results["editorFind"] = find; finish()
                }
            }
        }
        if let c = controller(), c.window?.isVisible == true {
            results["windowVisibleAtMs"] = now()
            log(String(format: "window visible at %.0f ms", now()))
            jumpPass(c, fractions: [1.0, 0.5, 0.75, 0.25, 0.9, 0.5]) {
              watchEditor(c, samples: 15) {
                scrollPass(c, name: "during-load", steps: 32, interval: 0.125) {
                    waitUntilLoaded(c, deadline: Date().addingTimeInterval(120)) {
                        settle(c, samples: 60) {
                            scrollPass(c, name: "after-load", steps: 32, interval: 0.06) {
                                // HASHMARK_AUDIT_FRAMES_ONLY=1: stop after the scroll frames (the old
                                // build's exports block the app for many minutes).
                                if ProcessInfo.processInfo.environment["HASHMARK_AUDIT_FRAMES_ONLY"] == "1" { finish() } else { checks(c) }
                            }
                        }
                    }
                }
              }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { waitForWindow() }
    }

    // MARK: Scrolling and snapshots

    /// Without scrolling, watches whether the editor's visible text moves on its own (while the
    /// rest of the document is styled in the background, which in Live mode changes line heights).
    private static func watchEditor(_ c: DocumentWindowController, samples: Int, then next: @escaping () -> Void) {
        var rows: [[String: Any]] = []
        var remaining = samples
        func sample() {
            guard remaining > 0 else { results["editorWatch"] = rows; return next() }
            remaining -= 1
            let visible = editorVisibleRange(c)
            var row: [String: Any] = ["ms": now(), "firstVisibleChar": visible.location]
            if let scrollView = c.textView.enclosingScrollView { row["scrollY"] = scrollView.contentView.bounds.origin.y }
            rows.append(row)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { sample() }
        }
        sample()
    }

    /// Jumps (like dragging the scroller or pressing Cmd-Down) right after the window appears.
    private static func jumpPass(_ c: DocumentWindowController, fractions: [Double], then next: @escaping () -> Void) {
        var rest = fractions
        func step() {
            guard !rest.isEmpty else { return next() }
            let fraction = rest.removeFirst()
            scroll(c, to: fraction)
            DispatchQueue.main.async {
                capture(c, pass: "jump", index: fractions.count - rest.count - 1, fraction: fraction) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { step() }
                }
            }
        }
        step()
    }

    private static func scrollPass(_ c: DocumentWindowController, name: String, steps: Int, interval: Double,
                                   then next: @escaping () -> Void) {
        var step = 0
        func tick() {
            guard step <= steps else { next(); return }
            let fraction = Double(step) / Double(steps)
            step += 1
            scroll(c, to: fraction)
            // Let the scroll land and draw before measuring and capturing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                capture(c, pass: name, index: step - 1, fraction: fraction) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + interval) { tick() }
                }
            }
        }
        tick()
    }

    /// Parks the preview at the middle and watches, without scrolling, whether what's at the
    /// top of the view moves on its own (e.g. when diagrams finish and the page is re-rendered).
    private static func settle(_ c: DocumentWindowController, samples: Int, then next: @escaping () -> Void) {
        scroll(c, to: 0.5)
        var settle: [[String: Any]] = []
        var remaining = samples
        func sample() {
            guard remaining > 0 else { results["settle"] = settle; next(); return }
            remaining -= 1
            let script = """
            let top = null;
            for (const n of document.querySelectorAll('#mdr-content > [data-line]')) {
              if (n.getBoundingClientRect().bottom > 0) { top = parseInt(n.getAttribute('data-line'), 10); break; }
            }
            return { scrollY: window.scrollY, topLine: top, scrollHeight: document.documentElement.scrollHeight };
            """
            c.preview.evaluateInBridgeWorld(script) { result in
                var row: [String: Any] = ["ms": now()]
                if case .success(let value) = result, let dict = value as? [String: Any] { row.merge(dict) { a, _ in a } }
                settle.append(row)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { sample() }
            }
        }
        sample()
    }

    private static func scroll(_ c: DocumentWindowController, to fraction: Double) {
        injectOverrideIfNeeded(c)
        if let scrollView = c.textView.enclosingScrollView, let doc = scrollView.documentView {
            let maxY = max(0, doc.frame.height - scrollView.contentView.bounds.height)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY * fraction))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if c.isPreviewLoaded {
            c.preview.evaluateInBridgeWorld("window.scrollTo(0, \(fraction) * Math.max(0, document.documentElement.scrollHeight - window.innerHeight)); return 1;") { _ in }
        }
    }

    private static func editorVisibleRange(_ c: DocumentWindowController) -> NSRange {
        guard let lm = c.textView.layoutManager, let tc = c.textView.textContainer else { return NSRange() }
        var rect = c.textView.visibleRect
        rect.origin.y -= c.textView.textContainerOrigin.y
        let glyphs = lm.glyphRange(forBoundingRectWithoutAdditionalLayout: rect, in: tc)
        return lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    private static func capture(_ c: DocumentWindowController, pass: String, index: Int, fraction: Double,
                                done: @escaping () -> Void) {
        var frame: [String: Any] = ["pass": pass, "index": index, "fraction": fraction, "ms": now()]
        let visible = editorVisibleRange(c)
        frame["editorVisible"] = [visible.location, visible.length]
        #if HASHMARK_AUDIT_V2
        frame["editorUnstyledVisibleChars"] = c.highlighterForAudit.unstyledCount(in: visible)
        frame["wholeDocumentRendered"] = c.hasShownRender
        frame["wordCountText"] = c.wordCountTextForAudit
        #endif
        frame["wordCountLabel"] = c.statistics.words
        if let scrollView = c.textView.enclosingScrollView, let doc = scrollView.documentView {
            frame["editorDocHeight"] = doc.frame.height
            frame["editorScrollY"] = scrollView.contentView.bounds.origin.y
        }
        let editorName = String(format: "%@-%02d-editor.png", pass, index)
        if let view = c.textView.enclosingScrollView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir!.appendingPathComponent(editorName))
        }
        guard c.isPreviewLoaded else {
            frames.append(frame)
            return done()
        }
        let script = """
        const c = document.getElementById('mdr-content');
        const pts = [0.15, 0.5, 0.85].map(f => document.elementFromPoint(window.innerWidth / 2, window.innerHeight * f));
        const blank = pts.every(e => !e || e === c || e === document.body || e === document.documentElement);
        return { scrollY: window.scrollY, scrollHeight: document.documentElement.scrollHeight,
                 blocks: c ? c.childElementCount : 0, textLength: c ? c.textContent.length : 0, blankViewport: blank };
        """
        c.preview.evaluateInBridgeWorld(script) { result in
            if case .success(let value) = result, let dict = value as? [String: Any] {
                for (k, v) in dict { frame["preview." + k] = v }
            }
            let config = WKSnapshotConfiguration()
            c.preview.webView.takeSnapshot(with: config) { image, _ in
                if let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: outDir!.appendingPathComponent(String(format: "%@-%02d-preview.png", pass, index)))
                }
                frames.append(frame)
                done()
            }
        }
    }

    /// HASHMARK_AUDIT_MODE=window-png: pictures of the window (title bar, toolbar, content) as
    /// drawn by AppKit, alone and then with a second document open as a tab (window.png, tabs.png).
    private static func windowPictures(_ c: DocumentWindowController) {
        func save(_ window: NSWindow?, _ name: String) {
            guard let frame = window?.contentView?.superview,
                  let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
            frame.cacheDisplay(in: frame.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: outDir!.appendingPathComponent(name))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            save(c.window, "window.png")
            let file = c.markdownDocument!.fileURL!
            let copy = file.deletingLastPathComponent().appendingPathComponent("Second " + file.lastPathComponent)
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: file, to: copy)
            NSDocumentController.shared.openDocument(withContentsOf: copy, display: true) { document, _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    let window = (document as? MarkdownDocument)?.mainController?.window
                    results["tabbedWindows"] = window?.tabbedWindows?.count ?? 1
                    save(window, "tabs.png")
                    finish()
                }
            }
        }
    }

    /// HASHMARK_AUDIT_MODE=math: every expression renders. Scrolls the preview from top to
    /// bottom without pausing (math renders as it nears the screen; stalls are logged), then goes
    /// to the document's last expression, checks it and everything near the screen is rendered,
    /// and saves a snapshot (math-end-preview.png).
    private static func mathCheck(_ c: DocumentWindowController) {
        func js(_ script: String, _ then: @escaping (Any?) -> Void) {
            c.preview.evaluateInBridgeWorld(script) { then(try? $0.get()) }
        }
        js("const c = document.getElementById('mdr-content'); return { pending: document.querySelectorAll('.mdr-math-pending').length, blocks: c ? c.childElementCount : -1, last: c && c.lastElementChild ? c.lastElementChild.textContent.slice(0, 80) : '' }") { pendingAtLoad in
            results["mathPendingAtLoad"] = pendingAtLoad
            var step = 0
            var stepTimes: [Double] = []
            let steps = Int(ProcessInfo.processInfo.environment["HASHMARK_AUDIT_MATH_STEPS"] ?? "") ?? 200
            let t0 = now()
            func scroll() {
                guard step <= steps else { return last() }
                let ts = now()
                js("window.scrollTo(0, (document.documentElement.scrollHeight - innerHeight) * \(Double(step) / Double(steps))); return true") { _ in
                    let ms = now() - ts
                    stepTimes.append(ms)
                    results["mathScrollStepMaxMs"] = stepTimes.max()
                    results["mathScrollStepsOver100"] = stepTimes.filter { $0 > 100 }.count
                    results["mathScrollStepMedianMs"] = stepTimes.sorted()[stepTimes.count / 2]
                    step += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { scroll() }
                }
            }
            func last() {
                results["mathScrollMs"] = now() - t0
                js("""
                    const all = document.querySelectorAll('#mdr-content .mdr-math');
                    const m = all[all.length - 1];
                    m.scrollIntoView({ block: 'center' });
                    return { total: all.length, tex: m.getAttribute('data-tex') };
                    """) { info in
                    results["mathLast"] = info
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        js("""
                            const all = document.querySelectorAll('#mdr-content .mdr-math');
                            const m = all[all.length - 1];
                            let near = 0; for (const e of document.querySelectorAll('.mdr-math-pending')) {
                              const r = e.getBoundingClientRect(); if (r.bottom > -innerHeight && r.top < 2 * innerHeight) near++; }
                            const block = m.closest('[data-line]');
                            return { stats: window.__mdr.mathStats(), rendered: !!m.querySelector('math'), pendingNearScreen: near,
                                     pendingInDocument: document.querySelectorAll('.mdr-math-pending').length,
                                     block: block ? block.textContent.slice(0, 120) : '', line: block ? block.getAttribute('data-line') : null };
                            """) { check in
                            results["mathLastCheck"] = check
                            c.preview.webView.takeSnapshot(with: WKSnapshotConfiguration()) { image, _ in
                                if let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                                    try? rep.representation(using: .png, properties: [:])?.write(to: outDir!.appendingPathComponent("math-end-preview.png"))
                                }
                                finish()
                            }
                        }
                    }
                }
            }
            scroll()
        }
    }

    private static func waitUntilLoaded(_ c: DocumentWindowController, deadline: Date, then next: @escaping () -> Void) {
        #if HASHMARK_AUDIT_V2
        let editorDone = c.highlighterForAudit.progressiveCursor == nil
        #else
        let editorDone = true
        #endif
        guard Date() < deadline else {
            results["loadedBeforeDeadline"] = false
            log("timed out waiting for the whole document")
            return next()
        }
        guard c.isPreviewLoaded else {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { waitUntilLoaded(c, deadline: deadline, then: next) }
        }
        // The whole document is in the page when its last block (the AUDITEND paragraph) is.
        c.preview.evaluateInBridgeWorld("const c = document.getElementById('mdr-content'); return !!(c && c.lastElementChild && c.lastElementChild.textContent.includes('AUDITEND'));") { result in
            let inPage = (try? result.get()) as? Bool ?? false
            if inPage && editorDone {
                results["loadedAtMs"] = now()
                results["loadedBeforeDeadline"] = true
                log(String(format: "whole document in page and editor styled at %.0f ms", now()))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { next() }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { waitUntilLoaded(c, deadline: deadline, then: next) }
            }
        }
    }

    // MARK: Checks

    private static func checks(_ c: DocumentWindowController) {
        let text = c.textView.string
        let ns = text as NSString
        // Word count shown vs. counted now on the whole text (the audit's own count; not app time).
        var t = now()
        let counted = DocumentStatistics.compute(text)
        results["wordCount"] = ["shown": c.statistics.words, "countedNow": counted.words, "equal": c.statistics == counted,
                                "auditCountMs": now() - t]

        // Editor accessibility value (what VoiceOver reads in the editor).
        t = now()
        let axValue = (c.textView.accessibilityValue() as? String) ?? ""
        results["editorAccessibilityValue"] = ["length": (axValue as NSString).length, "documentLength": ns.length,
                                               "containsEnd": axValue.contains("AUDITEND"), "containsMiddle": axValue.contains("AUDITMIDDLE"),
                                               "ms": now() - t]

        // Find in the editor: Edit ▸ Find ▸ Find Next with the word on the find pasteboard. With the
        // find bar, AppKit searches large texts asynchronously, so the result is checked after a wait.
        editorFind(c, words: ["AUDITSTART", "AUDITMIDDLE", "AUDITEND"], results: [:]) { find in
            results["editorFind"] = find
            exportChecks(c)
        }
    }

    private static func editorFind(_ c: DocumentWindowController, words: [String], results find: [String: Any],
                                   then next: @escaping ([String: Any]) -> Void) {
        guard let word = words.first else { return next(find) }
        let ns = c.textView.string as NSString
        c.window?.makeFirstResponder(c.textView)
        c.textView.setSelectedRange(NSRange(location: 0, length: 0))
        // As a user does it: Cmd-F shows the find bar, type the word into its search field,
        // then Return (the field editor's insertNewline, as a key press sends it; asking the
        // text view for Find Next directly while the field has focus doesn't search).
        func action(_ a: NSTextFinder.Action) { let item = NSMenuItem(); item.tag = a.rawValue; c.textView.performTextFinderAction(item) }
        func editableField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let f = editableField(in: sub) { return f } }
            return nil
        }
        action(.showFindInterface)
        guard let bar = c.textView.enclosingScrollView?.findBarView, let field = editableField(in: bar) else {
            var updated = find
            updated[word] = ["error": "find bar has no search field"]
            return editorFind(c, words: Array(words.dropFirst()), results: updated, then: next)
        }
        c.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        field.currentEditor()?.insertText(word)
        let t0 = now()
        field.currentEditor()?.insertNewline(nil)
        var waited = 0
        func check() {
            let ok = NSEqualRanges(c.textView.selectedRange(), ns.range(of: word))
            if ok || waited >= 100 {
                var updated = find
                updated[word] = ["found": ok, "ms": now() - t0, "selected": NSStringFromRange(c.textView.selectedRange())]
                return editorFind(c, words: Array(words.dropFirst()), results: updated, then: next)
            }
            waited += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check() }
        }
        check()
    }

    private static func exportChecks(_ c: DocumentWindowController) {
        // Export HTML: the menu's code path (render in the background, build the file in the
        // background), minus the save panel.
        withTimeout(300, "exportHTML", { done in
            let t0 = now()
            #if HASHMARK_AUDIT_V2
            c.renderForExport { body in
                DispatchQueue.global().async {
                    let data = DocumentWindowController.exportHTMLData(body: body, title: "audit", themeCSS: "")
                    let ms = now() - t0
                    // The audit's own checks, off the main thread so they don't show up as app stalls.
                    let html = String(decoding: data, as: UTF8.self)
                    let summary: [String: Any] = ["ms": ms, "bytes": html.utf8.count,
                                                  "containsStart": html.contains("AUDITSTART"), "containsMiddle": html.contains("AUDITMIDDLE"),
                                                  "containsEnd": html.contains("AUDITEND")]
                    DispatchQueue.main.async {
                        results["exportHTML"] = summary
                        log("export HTML done"); done()
                    }
                }
            }
            #else
            c.flushRender {
                let html = String(decoding: c.exportHTMLData(), as: UTF8.self)
                results["exportHTML"] = ["ms": now() - t0, "bytes": html.utf8.count,
                                         "containsStart": html.contains("AUDITSTART"), "containsMiddle": html.contains("AUDITMIDDLE"),
                                         "containsEnd": html.contains("AUDITEND")]
                log("export HTML done"); done()
            }
            #endif
        }, then: { previewChecks(c) })
    }

    /// WebKit's accessibility tree for the preview, queried in the app: the web area's search
    /// (what VoiceOver's VO-F uses) for words at the start, middle and end of the document.
    private static func previewAccessibility(_ c: DocumentWindowController) -> [String: Any] {
        var out: [String: Any] = [:]
        func role(_ e: Any) -> String { ((e as AnyObject).accessibilityAttributeValue?(.role) as? String) ?? "?" }
        func kids(_ e: Any) -> [Any] { ((e as AnyObject).accessibilityAttributeValue?(.children) as? [Any]) ?? [] }
        var queue: [Any] = [c.preview.webView], web: Any?
        var seen = 0
        while !queue.isEmpty, seen < 200, web == nil {
            let e = queue.removeFirst(); seen += 1
            if role(e) == "AXWebArea" { web = e } else { queue += kids(e) }
        }
        out["webAreaFound"] = web != nil
        guard let web else { return out }
        out["webAreaChildren"] = kids(web).count
        for word in ["AUDITSTART", "AUDITMIDDLE", "AUDITEND"] {
            let predicate: [String: Any] = ["AXSearchKey": "AXAnyTypeSearchKey", "AXSearchText": word, "AXDirection": "AXDirectionNext",
                                            "AXResultsLimit": 1, "AXImmediateDescendantsOnly": false]
            let t0 = now()
            let found = (web as AnyObject).accessibilityAttributeValue?(NSAccessibility.ParameterizedAttribute(rawValue: "AXUIElementsForSearchPredicate"),
                                                                       forParameter: predicate) as? [Any]
            out[word] = ["found": !(found ?? []).isEmpty, "ms": now() - t0, "role": found?.first.map(role) ?? ""]
        }
        return out
    }

    /// Find in the preview as a user does it: focus the preview, Edit ▸ Find (Cmd-F), type the
    /// word into the find bar, Find Next (Cmd-G); found when the page selects the word.
    private static func previewMenuFind(_ c: DocumentWindowController, done: @escaping () -> Void) {
        c.window?.makeFirstResponder(c.preview.webView)
        func menu(_ action: NSTextFinder.Action) -> Bool {
            let item = NSMenuItem(title: "", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
            item.tag = action.rawValue
            if NSApp.keyWindow === c.window { return NSApp.sendAction(item.action!, to: nil, from: item) }
            // Not key (launched from a script): the same responder chain, walked by hand. Like
            // the menu, validate the item first, then send it.
            var responder: NSResponder? = c.window?.firstResponder
            while let r = responder, !r.responds(to: item.action) { responder = r.nextResponder }
            guard let target = responder else { return false }
            if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) { return false }
            return NSApp.sendAction(item.action!, to: target, from: item)
        }
        func editableField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let f = editableField(in: sub) { return f } }
            return nil
        }
        let reached = menu(.showFindInterface)
        guard reached, let bar = c.previewFindBarForTesting, let field = editableField(in: bar) else {
            results["previewFindEnd"] = ["found": false, "error": reached ? "no find bar" : "Find reaches nothing"]
            return done()
        }
        c.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        field.currentEditor()?.insertText("AUDITEND")
        let t0 = now()
        _ = menu(.nextMatch)
        func check() {
            c.preview.evaluateInBridgeWorld("return String(window.getSelection())") { result in
                if (try? result.get()) as? String == "AUDITEND" {
                    results["previewFindEnd"] = ["found": true, "ms": now() - t0, "via": "Edit ▸ Find, find bar, Find Next",
                                                 "viewMode": String(describing: c.viewMode)]
                    c.window?.makeFirstResponder(c.textView)
                    return done()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { check() }
            }
        }
        check()
    }

    private static func previewChecks(_ c: DocumentWindowController) {
        // Find in the preview as a user does it: focus the preview, Edit ▸ Find (Cmd-F), type
        // the word into the find bar, Find Next (Cmd-G); found when the page selects the word.
        withTimeout(120, "previewFindEnd", { done in previewMenuFind(c, done: done) }, then: {
            if ProcessInfo.processInfo.environment["HASHMARK_AUDIT_SKIP_PRINT"] == "1" { return accessibilityLast(c) }
            withTimeout(printTimeout, "exportPDF", { done in
                // Export PDF (the menu's code path, minus the save panel).
                let pdfURL = outDir!.appendingPathComponent("export.pdf")
                let t0 = now()
                c.exportPDF(to: pdfURL) { ok in
                    results["exportPDF"] = pdfSummary(pdfURL, ok: ok, ms: now() - t0)
                    log("export PDF done"); done()
                }
            }, then: {
                printCheck(c) { accessibilityLast(c) }
            })
        })
    }

    /// Print: File ▸ Print's code path (minus the print panel), printed to a PDF file.
    private static func printCheck(_ c: DocumentWindowController, then next: @escaping () -> Void) {
        withTimeout(printTimeout, "print", { done in
            let printURL = outDir!.appendingPathComponent("print.pdf")
            let t0 = now()
            c.markdownDocument?.preparePrint {
                results["printPreparedMs"] = now() - t0
                guard let doc = c.markdownDocument, let window = c.window,
                      let operation = try? doc.printOperation(withSettings: [.jobDisposition: NSPrintInfo.JobDisposition.save,
                                                                            .jobSavingURL: printURL]) else {
                    results["print"] = ["ok": false]; return done()
                }
                operation.showsPrintPanel = false
                operation.showsProgressPanel = false
                PrintDelegate.shared.completion = { ok in
                    DispatchQueue.main.async {
                        results["print"] = pdfSummary(printURL, ok: ok, ms: now() - t0)
                        log(String(format: "print done in %.1f s", (now() - t0) / 1000)); done()
                    }
                }
                operation.runModal(for: window, delegate: PrintDelegate.shared,
                                   didRun: #selector(PrintDelegate.didRun(_:success:contextInfo:)), contextInfo: nil)
            }
        }, then: next)
    }

    /// Last, because it turns on WebKit's accessibility tree for the page (as VoiceOver does):
    /// the preview's accessibility search, then how long one re-render takes with it on.
    private static func accessibilityLast(_ c: DocumentWindowController) {
        let t0 = now()
        results["previewAccessibility"] = previewAccessibility(c)
        results["previewAccessibilityMs"] = now() - t0
        log("preview accessibility done")
        withTimeout(300, "rerenderWithAccessibilityOn", { done in
            let t1 = now()
            c.flushRender {
                results["rerenderWithAccessibilityOnMs"] = now() - t1
                log("re-render with accessibility on done"); done()
            }
        }, then: { finish() })
    }

    private static func findView(in view: NSView?, where match: (NSView) -> Bool) -> NSView? {
        guard let view else { return nil }
        if match(view) { return view }
        for sub in view.subviews { if let found = findView(in: sub, where: match) { return found } }
        return nil
    }

    private static func pdfSummary(_ url: URL, ok: Bool, ms: Double) -> [String: Any] {
        guard ok, let pdf = PDFDocument(url: url) else { return ["ok": false, "ms": ms] }
        var hasEnd = false, hasStart = false
        // Search the last and first pages (extracting text from every page of a huge PDF is slow).
        for index in stride(from: pdf.pageCount - 1, through: max(0, pdf.pageCount - 40), by: -1) where !hasEnd {
            hasEnd = pdf.page(at: index)?.string?.contains("AUDITEND") ?? false
        }
        for index in 0..<min(5, pdf.pageCount) where !hasStart {
            hasStart = pdf.page(at: index)?.string?.contains("AUDITSTART") ?? false
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return ["ok": true, "ms": ms, "pages": pdf.pageCount, "bytes": size, "containsStart": hasStart, "containsEnd": hasEnd]
    }

    private static func finish() {
        results["frames"] = frames
        if let data = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: outDir!.appendingPathComponent("results.json"))
        }
        log("done")
        // Stay open briefly so scripts/audit-ax.swift can query the accessibility tree.
        if ProcessInfo.processInfo.environment["HASHMARK_AUDIT_STAY"] == nil { exit(0) }
    }

    final class PrintDelegate: NSObject {
        static let shared = PrintDelegate()
        var completion: ((Bool) -> Void)?
        @objc func didRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
            completion?(success)
        }
    }
}
#endif
