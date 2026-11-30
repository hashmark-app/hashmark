import Foundation
import HashmarkCore

/// A document's first render, started in the background as soon as its file is read (before
/// its window is built), in stages: enough for the first screen, then the opening of a very
/// large document, then the whole document. Each stage renders in parallel; whichever is
/// furthest along when the window can show it is what the preview shows.
final class StagedRender {
    struct Stage {
        let rendered: RenderedMarkdown
        /// 0 = first screen, 1 = opening, `Stage.whole` = the whole document.
        let level: Int
        var isWhole: Bool { level == Self.whole }
        static let whole = Int.max
    }

    /// Documents at least this long (UTF-8 bytes) show a first-screen part first...
    static let firstScreenThreshold = 48 * 1024
    /// ...of about this much text (several screens of prose; cut at a block boundary).
    static let firstScreenLength = 12 * 1024

    let options: RenderOptions
    private let lock = NSLock()
    private var finished: [Stage] = []
    private var observer: ((Stage) -> Void)?

    init(source: String, options: RenderOptions) {
        self.options = options
        let bytes = source.utf8.count
        var lengths: [Int] = []
        if bytes >= Self.firstScreenThreshold { lengths.append(Self.firstScreenLength) }
        if bytes >= MarkdownRenderer.openingThreshold { lengths.append(MarkdownRenderer.openingLength) }
        wholeSource = source
        guard !lengths.isEmpty else { startWhole(); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // The parts are cut (one pass) and rendered at once, each on its own thread.
            for (level, part) in MarkdownRenderer.openingParts(of: source, lengths: lengths).enumerated() {
                MarkdownRenderer.renderInBackground(part, options: options) { self?.finish(Stage(rendered: $0, level: level)) }
            }
        }
        // The whole document isn't needed for the first screen: it starts once the window is
        // up (`startWhole()`), leaving the processor to the window and the first screen until then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.startWhole() }
    }

    private var wholeSource: String?

    /// Starts rendering the whole document, if it hasn't started (any thread).
    func startWhole() {
        let source = lock.withLock { () -> String? in
            defer { wholeSource = nil }
            return wholeSource
        }
        guard let source else { return }
        MarkdownRenderer.renderInBackground(source, options: options) { [weak self] in self?.finish(Stage(rendered: $0, level: Stage.whole)) }
    }

    /// Calls `handler` on the main thread with each stage as it finishes, starting with any
    /// already finished.
    func observe(_ handler: @escaping (Stage) -> Void) {
        let done = lock.withLock { () -> [Stage] in
            observer = handler
            return finished
        }
        for stage in done.sorted(by: { $0.level < $1.level }) { handler(stage) }
    }

    private func finish(_ stage: Stage) {
        let handler = lock.withLock { () -> ((Stage) -> Void)? in
            finished.append(stage)
            return observer
        }
        guard let handler else { return }
        DispatchQueue.main.async { handler(stage) }
    }
}
