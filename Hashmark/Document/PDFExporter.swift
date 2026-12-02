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

    /// How many parts print at once. Six was the most that still left the main thread free.
    static func workerCount(parts: Int, cores: Int) -> Int {
        min(parts, max(1, min(6, cores - 2)))
    }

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

    /// File ▸ Export as PDF for a document that isn't open (the `hashmark` tool's export): the
    /// whole document rendered, diagrams drawn, printed in parts and joined into `url`. Relative
    /// images resolve from `directory`. Calls `completion` on the main thread.
    static func export(markdown: String, title: String, directory: URL?, to url: URL,
                       completion: @escaping (Result<Void, Error>) -> Void) {
        MarkdownRenderer.renderInBackground(markdown, options: RenderOptions()) { rendered in
            DispatchQueue.main.async {
                let finish = {
                    let html = HTMLSanitizer.resolvingDiagrams(in: rendered.html, sources: rendered.pendingDiagrams)
                    let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
                    make(html: html, title: title, directory: directory, printInfo: printInfo) { exporter in
                        exporter.run(to: url, completion: completion)
                    }
                }
                let unfinished = rendered.pendingDiagrams.filter { HTMLSanitizer.diagramMarkup(for: $0) == nil }
                if unfinished.isEmpty { finish() } else { MermaidRenderer.shared.render(unfinished) { finish() } }
            }
        }
    }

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
        // Each part is its own web content process. Half the cores left a 10 MB export
        // (about 100 parts) waiting on four web views, at the 30 s bar. Leave two cores
        // for the app and the joiner, and cap at six: more views stalled the main thread.
        let cores = ProcessInfo.processInfo.activeProcessorCount
        var count = Self.workerCount(parts: parts.count, cores: cores)
        #if HASHMARK_AUDIT
        if let n = Int(ProcessInfo.processInfo.environment["HASHMARK_AUDIT_PDF_WORKERS"] ?? "") { count = min(parts.count, n) }
        #endif
        OpenTrace.mark("export PDF: \(parts.count) parts, \(count) web views")
        addWorkers(count)
    }

    /// One web view at a time, and only after the previous one's page is ready. Creating
    /// several on the same turn, or starting the next before the first had loaded, held the
    /// main thread for over 100 ms.
    private func addWorkers(_ remaining: Int) {
        guard remaining > 0, !finished, nextPart < parts.count else { return }
        let worker = Worker(directory: directory)
        workers.append(worker)
        startNextPart(on: worker)
        worker.preview.whenPageReady { [weak self] in
            DispatchQueue.main.async { self?.addWorkers(remaining - 1) }
        }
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
            if self.printedParts.count == self.parts.count { OpenTrace.mark("export PDF: parts printed") }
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
                return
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
            // Math the preview renders lazily is rendered for print here, a part at a time.
            guard !html.contains("mdr-math-pending") else {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let resolved = HTMLSanitizer.resolvingMath(in: html, output: "html")
                    DispatchQueue.main.async { self?.print(resolved, printInfo: printInfo, completion: completion) }
                }
                return
            }
            preview.setHTML(html) { [weak self] in
                guard let self else { return }
                self.preview.whenMathFontsLoaded { [weak self] in self?.runPrint(printInfo: printInfo, completion: completion) }
            }
        }

        private func runPrint(printInfo: NSPrintInfo, completion: @escaping (Bool) -> Void) {
            let operation = preview.makePrintOperation(printInfo: printInfo)
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            printed = completion
            operation.runModal(for: window, delegate: self,
                               didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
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

/// Appends PDF files' pages, in order, to one PDF file, by copying their objects: nothing is
/// redrawn or re-encoded, so it runs at the speed of the disk. (Redrawing each page with
/// CoreGraphics took ~1.6 ms a page, ~3.4 ms with typeset math: as long as printing the
/// pages, for a 10 MB document.) Each part's page tree becomes a branch of the new one, so
/// its pages, their links and what they inherit stay exactly as WebKit wrote them.
/// (WebKit writes plain PDFs: one revision, a classic cross-reference table. A part that
/// isn't one fails the export with an error rather than producing a broken file.)
final class PDFJoiner {
    private let output: FileHandle
    private let outputURL: URL
    private let title: String
    private var offset = 0
    /// Byte offset of each object in the output, by object number (1-based; [0] unused).
    private var offsets: [Int] = [0, 0]
    /// The parts' page trees (object numbers in the output) and their page counts.
    private var branches: [(object: Int, count: Int)] = []
    private var closed = false
    /// The root page tree's object number (written last, at `close()`).
    private let rootPages = 1

    init?(output: URL, title: String) {
        guard FileManager.default.createFile(atPath: output.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: output) else { return nil }
        self.output = handle
        outputURL = output
        self.title = title
        write(Data("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n".utf8))
    }

    private func write(_ data: Data) {
        output.write(data)
        offset += data.count
    }

    private func reserve() -> Int {
        offsets.append(0)
        return offsets.count - 1
    }

    func append(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let part = PDFPart(data) else { throw CocoaError(.fileReadCorruptFile) }
        let base = offsets.count - 1 // part object n becomes base + n
        offsets.append(contentsOf: [Int](repeating: 0, count: part.size - 1))
        for (number, range) in part.objects {
            var object = PDFPart.renumbered(data[range], number: number, base: base)
            if number == part.pagesObject {
                // The part's page tree, now a branch of the document's.
                object = PDFPart.insertingParent(into: object, parent: rootPages)
            }
            offsets[base + number] = offset
            write(object)
        }
        branches.append((base + part.pagesObject, part.pageCount))
    }

    func close() {
        guard !closed else { return }
        closed = true
        let catalog = reserve(), info = reserve()
        func object(_ number: Int, _ body: String) {
            offsets[number] = offset
            write(Data("\(number) 0 obj\n\(body)\nendobj\n".utf8))
        }
        let kids = branches.map { "\($0.object) 0 R" }.joined(separator: " ")
        object(rootPages, "<< /Type /Pages /Kids [ \(kids) ] /Count \(branches.reduce(0) { $0 + $1.count }) >>")
        object(catalog, "<< /Type /Catalog /Pages \(rootPages) 0 R >>")
        let titleHex = Data([0xFE, 0xFF] + Array(title.utf16).flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }).map { String(format: "%02X", $0) }.joined()
        object(info, "<< /Title <\(titleHex)> /Creator (Hashmark) /Producer (Hashmark) >>")
        let xref = offset
        var table = "xref\n0 \(offsets.count)\n0000000000 65535 f \n"
        for number in 1..<offsets.count {
            table += offsets[number] > 0 ? String(format: "%010d 00000 n \n", offsets[number]) : "0000000000 00000 f \n"
        }
        table += "trailer\n<< /Size \(offsets.count) /Root \(catalog) 0 R /Info \(info) 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        write(Data(table.utf8))
        try? output.close()
    }
}

/// A PDF as WebKit prints it (one file revision, a classic cross-reference table): its
/// objects' byte ranges, and its page tree.
struct PDFPart {
    let size: Int
    var objects: [(number: Int, range: Range<Int>)] = []
    var pagesObject = 0
    var pageCount = 0

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard let startxref = Self.lastIndex(of: Array("startxref".utf8), in: bytes) else { return nil }
        var i = startxref + 9
        guard let xrefOffset = Self.integer(bytes, &i), xrefOffset < bytes.count,
              Self.matches(bytes, at: xrefOffset, "xref") else { return nil }
        i = xrefOffset + 4
        var entries: [(Int, Int)] = [] // (object, offset)
        var total = 0
        // Subsections: "first count" then count 20-byte entries, up to "trailer".
        while true {
            Self.skipSpace(bytes, &i)
            if Self.matches(bytes, at: i, "trailer") { break }
            guard let first = Self.integer(bytes, &i), let count = Self.integer(bytes, &i) else { return nil }
            Self.skipSpace(bytes, &i)
            for k in 0..<count {
                let entry = i + k * 20
                guard entry + 18 <= bytes.count else { return nil }
                // In use, and really there: CoreGraphics lists some unwritten objects as in use at offset 0.
                if bytes[entry + 17] == UInt8(ascii: "n"), let off = Int(String(decoding: bytes[entry..<(entry + 10)], as: UTF8.self)),
                   off > 0, off < bytes.count, Self.matches(bytes, at: off, "\(first + k) 0 obj") {
                    entries.append((first + k, off))
                }
            }
            i += count * 20
            total = max(total, first + count)
        }
        size = total
        let trailer = String(decoding: bytes[i..<min(bytes.count, i + 512)], as: UTF8.self)
        guard let root = Self.reference(after: "/Root", in: trailer) else { return nil }
        // Each object runs to the next one (or the cross-reference table).
        let sorted = entries.sorted { $0.1 < $1.1 }
        for (k, entry) in sorted.enumerated() {
            let end = k + 1 < sorted.count ? sorted[k + 1].1 : xrefOffset
            guard entry.1 < end else { return nil }
            objects.append((entry.0, entry.1..<end))
        }
        func text(_ number: Int) -> String? {
            guard let range = objects.first(where: { $0.number == number })?.range else { return nil }
            return String(decoding: bytes[range.lowerBound..<min(range.upperBound, range.lowerBound + 4096)], as: UTF8.self)
        }
        guard let catalog = text(root), let pages = Self.reference(after: "/Pages", in: catalog),
              let tree = text(pages), tree.contains("/Type /Pages"), !tree.contains("/Parent"),
              let countRange = tree.range(of: #"/Count (\d+)"#, options: .regularExpression),
              let count = Int(tree[countRange].dropFirst(7)) else { return nil }
        pagesObject = pages
        pageCount = count
    }

    /// The object with its number and the references in its dictionary (not its stream data)
    /// shifted by `base`.
    static func renumbered(_ object: Data, number: Int, base: Int) -> Data {
        let bytes = [UInt8](object)
        // Header: "n 0 obj".
        var i = 0
        skipSpace(bytes, &i)
        guard integer(bytes, &i) == number else { return object }
        let headerEnd = i
        let streamStart = index(of: Array("stream".utf8), in: bytes, from: headerEnd).flatMap { s -> Int? in
            // "stream" as the keyword after the dictionary, not inside a name like "/Substream".
            s > 0 && (bytes[s - 1] == 0x0A || bytes[s - 1] == 0x0D || bytes[s - 1] == 0x20 || bytes[s - 1] == UInt8(ascii: ">")) ? s : nil
        } ?? bytes.count
        // Latin-1 maps bytes to characters one to one, so strings in the dictionary survive exactly.
        let dictionary = String(data: Data(bytes[headerEnd..<streamStart]), encoding: .isoLatin1) ?? ""
        let shifted = shiftReferences(in: dictionary, by: base)
        var out = Data("\(number + base)".utf8)
        out += shifted.data(using: .isoLatin1) ?? Data(bytes[headerEnd..<streamStart])
        out += Data(bytes[streamStart...])
        return out
    }

    private static let referencePattern = try! NSRegularExpression(pattern: #"(?<![0-9.])(\d+) (\d+) R(?![A-Za-z])"#)

    static func shiftReferences(in text: String, by base: Int) -> String {
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in referencePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let n = Int(ns.substring(with: match.range(at: 1)))!
            result += "\(n + base) \(ns.substring(with: match.range(at: 2))) R"
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// The (renumbered) page tree object with a /Parent entry.
    static func insertingParent(into object: Data, parent: Int) -> Data {
        let bytes = [UInt8](object)
        guard let open = index(of: Array("<<".utf8), in: bytes, from: 0) else { return object }
        var out = Data(bytes[..<(open + 2)])
        out += Data(" /Parent \(parent) 0 R".utf8)
        out += Data(bytes[(open + 2)...])
        return out
    }

    // MARK: Scanning

    static func matches(_ b: [UInt8], at i: Int, _ s: String) -> Bool {
        let p = Array(s.utf8)
        return i >= 0 && i + p.count <= b.count && Array(b[i..<(i + p.count)]) == p
    }
    static func skipSpace(_ b: [UInt8], _ i: inout Int) {
        while i < b.count, b[i] == 0x20 || b[i] == 0x0A || b[i] == 0x0D || b[i] == 0x09 || b[i] == 0x0C || b[i] == 0 { i += 1 }
    }
    static func integer(_ b: [UInt8], _ i: inout Int) -> Int? {
        skipSpace(b, &i)
        var n = 0, digits = 0
        while i < b.count, b[i] >= 0x30, b[i] <= 0x39 { n = n * 10 + Int(b[i] - 0x30); i += 1; digits += 1 }
        return digits > 0 ? n : nil
    }
    static func index(of p: [UInt8], in b: [UInt8], from: Int) -> Int? {
        guard let first = p.first, b.count >= p.count else { return nil }
        var i = from
        while i <= b.count - p.count {
            if b[i] == first, Array(b[i..<(i + p.count)]) == p { return i }
            i += 1
        }
        return nil
    }
    static func lastIndex(of p: [UInt8], in b: [UInt8]) -> Int? {
        var i = b.count - p.count
        while i >= 0 {
            if b[i] == p[0], Array(b[i..<(i + p.count)]) == p { return i }
            i -= 1
        }
        return nil
    }
    static func reference(after key: String, in text: String) -> Int? {
        guard let r = text.range(of: key + #"\s+(\d+)\s+0\s+R"#, options: .regularExpression) else { return nil }
        return Int(text[r].dropFirst(key.count).trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "")
    }
}
