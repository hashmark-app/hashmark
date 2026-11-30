import AppKit
import HashmarkCore

/// Prints rendered preview HTML to a PDF file, for File ▸ Export as PDF and for printing very
/// large documents.
///
/// WebKit's printing time grows much faster than the document: one job for a 10 MB document
/// (8,281 pages) took 24 minutes, almost all of it in WebKit laying out and painting the
/// whole page for every printed page. So a large document is printed in parts
/// (`HTMLChunker`, each part starting at a section heading where possible) by a few hidden
/// web views at once, and the parts' pages are joined into one PDF. A document that fits in
/// one part prints in one job, exactly as before.
final class PDFExporter: NSObject {
    /// HTML bytes per part. A part prints in about a second; much larger parts get slower per page.
    static var partBytes = 300_000

    let progress: Progress
    private let parts: [String]
    private let directory: URL?
    private let printInfo: NSPrintInfo
    private let title: String
    private let workDirectory: URL
    private var workers: [Worker] = []
    private var nextPart = 0
    private var printedParts = Set<Int>()
    private var nextToJoin = 0
    private var joiner: PDFJoiner?
    private let joinQueue = DispatchQueue(label: "Hashmark.PDFExporter.join", qos: .userInitiated)
    private let cancelled = CancelFlag()
    private var finished = false
    private var completion: ((Result<Void, Error>) -> Void)?
    private var destination: URL?
    /// Keeps a running export alive until it finishes.
    private static var running: Set<PDFExporter> = []

    /// Splits the HTML into parts in the background (tens of MB take a moment), then calls back on the main thread.
    static func make(html: String, title: String, directory: URL?, printInfo: NSPrintInfo,
                     completion: @escaping (PDFExporter) -> Void) {
        let info = printInfo.copy() as! NSPrintInfo
        DispatchQueue.global(qos: .userInitiated).async {
            let parts = HTMLChunker.parts(of: html, targetBytes: partBytes)
            DispatchQueue.main.async { completion(PDFExporter(parts: parts, title: title, directory: directory, printInfo: info)) }
        }
    }

    init(parts: [String], title: String, directory: URL?, printInfo: NSPrintInfo) {
        self.parts = parts
        self.title = title
        self.directory = directory
        self.printInfo = printInfo.copy() as! NSPrintInfo
        workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Hashmark-PDF-\(UUID().uuidString)", isDirectory: true)
        // Each part is printed, then joined (while later parts print).
        progress = Progress(totalUnitCount: Int64(parts.count > 1 ? parts.count * 2 : 1))
        super.init()
    }

    var partCount: Int { parts.count }

    /// Writes the PDF to `url`. Calls `completion` on the main thread.
    func run(to url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        destination = url
        self.completion = completion
        Self.running.insert(self)
        do {
            try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            if parts.count > 1 {
                guard let joiner = PDFJoiner(output: url, title: title) else { throw CocoaError(.fileWriteUnknown) }
                self.joiner = joiner
            }
        } catch {
            return finish(.failure(error))
        }
        // Enough web views to use the Mac's cores (each has its own web content process),
        // leaving one for joining.
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let count = min(parts.count, max(1, min(6, cores / 2)))
        OpenTrace.mark("export PDF: \(parts.count) parts, \(count) web views")
        addWorkers(count)
    }

    /// One web view at a time, each on its own turn of the run loop: creating several at once
    /// held up the main thread for over 100 ms.
    private func addWorkers(_ remaining: Int) {
        guard remaining > 0, !finished, nextPart < parts.count else { return }
        let worker = Worker(directory: directory)
        workers.append(worker)
        startNextPart(on: worker)
        DispatchQueue.main.async { [weak self] in self?.addWorkers(remaining - 1) }
    }

    func cancel() {
        guard !finished else { return }
        finish(.failure(CocoaError(.userCancelled)))
    }

    private func partURL(_ index: Int) -> URL { workDirectory.appendingPathComponent(String(format: "part-%05d.pdf", index)) }

    private func startNextPart(on worker: Worker) {
        guard !finished else { return }
        guard nextPart < parts.count else { return worker.close() }
        let index = nextPart
        nextPart += 1
        let info = printInfo.copy() as! NSPrintInfo
        info.jobDisposition = .save
        // A document in one part is printed straight to the destination.
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = parts.count == 1 ? destination : partURL(index)
        worker.print(parts[index], printInfo: info) { [weak self] ok in
            guard let self, !self.finished else { return }
            guard ok else { return self.finish(.failure(CocoaError(.fileWriteUnknown))) }
            self.progress.completedUnitCount += 1
            if self.parts.count == 1 { return self.finish(.success(())) }
            self.printedParts.insert(index)
            self.joinPrintedParts()
            self.startNextPart(on: worker)
        }
    }

    /// Joins printed parts in order, in the background, while later parts are still printing.
    private func joinPrintedParts() {
        guard let joiner else { return }
        while printedParts.contains(nextToJoin) {
            let index = nextToJoin, url = partURL(index)
            nextToJoin += 1
            let isLast = nextToJoin == parts.count
            let cancelled = cancelled
            joinQueue.async { [weak self] in
                guard !cancelled.isSet else { return }
                let result = Result { try joiner.append(url) }
                try? FileManager.default.removeItem(at: url)
                if isLast, case .success = result { joiner.close() }
                DispatchQueue.main.async {
                    guard let self, !self.finished else { return }
                    if case .failure(let error) = result { return self.finish(.failure(error)) }
                    self.progress.completedUnitCount += 1
                    if isLast {
                        OpenTrace.mark("export PDF: joined")
                        self.finish(.success(()))
                    }
                }
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !finished else { return }
        finished = true
        workers.forEach { $0.close() }
        workers = []
        if case .failure = result {
            cancelled.set()
            // Nothing half-written is left behind.
            let joiner = joiner, destination = destination
            joinQueue.async {
                joiner?.close()
                if let destination { try? FileManager.default.removeItem(at: destination) }
            }
        }
        let workDirectory = workDirectory
        joinQueue.async {
            #if HASHMARK_AUDIT
            if let keep = ProcessInfo.processInfo.environment["HASHMARK_AUDIT_KEEP_PDF_PARTS"] {
                try? FileManager.default.removeItem(atPath: keep)
                try? FileManager.default.moveItem(atPath: workDirectory.path, toPath: keep)
            }
            #endif
            try? FileManager.default.removeItem(at: workDirectory)
        }
        OpenTrace.mark("export PDF: done")
        completion?(result)
        completion = nil
        Self.running.remove(self)
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    /// A hidden web view (with the preview's page, styles and image access) that prints parts.
    private final class Worker: NSObject {
        let preview: PreviewController
        private let window: NSWindow
        private var printed: ((Bool) -> Void)?

        init(directory: URL?) {
            preview = PreviewController(allowRemoteImages: AppSettings.allowRemoteImages,
                                        themeCSS: PreviewThemes.theme(id: AppSettings.previewThemeID).css)
            preview.documentDirectory = directory
            // A print operation runs for a window; this one is never shown.
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 800), styleMask: [.borderless],
                              backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = preview.webView
            super.init()
        }

        func print(_ html: String, printInfo: NSPrintInfo, completion: @escaping (Bool) -> Void) {
            preview.setHTML(html) { [weak self] in
                guard let self else { return }
                let operation = self.preview.makePrintOperation(printInfo: printInfo)
                operation.showsPrintPanel = false
                operation.showsProgressPanel = false
                self.printed = completion
                operation.runModal(for: self.window, delegate: self,
                                   didRun: #selector(self.printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
            }
        }

        @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
            // AppKit may report the end of the job from its printing thread.
            DispatchQueue.main.async {
                let printed = self.printed
                self.printed = nil
                printed?(success)
            }
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }
}

/// Appends PDF files' pages, in order, to one PDF file. CoreGraphics redraws each page (text
/// stays text), and the pages' web links are added again (drawing a page leaves out its
/// annotations; WebKit's printed pages have no other kind).
final class PDFJoiner {
    private let context: CGContext
    private var closed = false

    init?(output: URL, title: String) {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info: [CFString: Any] = [kCGPDFContextCreator: "Hashmark", kCGPDFContextTitle: title]
        guard let context = CGContext(output as CFURL, mediaBox: &box, info as CFDictionary) else { return nil }
        self.context = context
    }

    func append(_ url: URL) throws {
        guard let document = CGPDFDocument(url as CFURL) else { throw CocoaError(.fileReadCorruptFile) }
        guard document.numberOfPages > 0 else { return }
        for number in 1...document.numberOfPages {
            guard let page = document.page(at: number) else { continue }
            var box = page.getBoxRect(.mediaBox)
            context.beginPage(mediaBox: &box)
            context.drawPDFPage(page)
            for link in Self.links(on: page) { context.setURL(link.url as CFURL, for: link.rect) }
            context.endPage()
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        context.closePDF()
    }

    /// The page's web links (Link annotations with a URI action) and where they are.
    static func links(on page: CGPDFPage) -> [(url: URL, rect: CGRect)] {
        guard let dictionary = page.dictionary else { return [] }
        var annotations: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Annots", &annotations), let annotations else { return [] }
        var links: [(URL, CGRect)] = []
        for i in 0..<CGPDFArrayGetCount(annotations) {
            var annotation: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(annotations, i, &annotation), let annotation else { continue }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(annotation, "Subtype", &subtype), let subtype, String(cString: subtype) == "Link" else { continue }
            var rectArray: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(annotation, "Rect", &rectArray), let rectArray, CGPDFArrayGetCount(rectArray) == 4 else { continue }
            var v = [CGPDFReal](repeating: 0, count: 4)
            for k in 0..<4 { _ = CGPDFArrayGetNumber(rectArray, k, &v[k]) }
            var action: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(annotation, "A", &action), let action else { continue }
            var uri: CGPDFStringRef?
            guard CGPDFDictionaryGetString(action, "URI", &uri), let uri,
                  let text = CGPDFStringCopyTextString(uri) as String?, let url = URL(string: text) else { continue }
            links.append((url, CGRect(x: min(v[0], v[2]), y: min(v[1], v[3]), width: abs(v[2] - v[0]), height: abs(v[3] - v[1]))))
        }
        return links
    }
}
