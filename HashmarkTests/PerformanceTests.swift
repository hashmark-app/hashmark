import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Open-time budget: a document must be on screen, editable, in under 200 ms,
/// and the rendered preview shortly after. Treated as a release blocker.
final class OpenPerformanceTests: XCTestCase {

    static func sampleDocument(sections: Int = 40) -> String {
        var text = "---\ntitle: Performance\n---\n# Big document\n\n"
        for i in 1...sections {
            text += """
            ## Section \(i)

            Some **bold** text, a [link](https://example.com/\(i)), `inline code`, math $x_\(i)^2$ and :rocket:.

            - [ ] task \(i)
            - [x] done \(i)

            ```swift
            func section\(i)(value: Int) -> String {
                let doubled = value * 2 // comment
                return "Section \\(doubled)"
            }
            ```

            | Column | Value |
            | ------ | ----- |
            | a\(i)  | \(i)  |

            > [!NOTE]
            > A note in section \(i).


            """
        }
        return text
    }

    private struct Timing { var window: Double; var preview: Double }

    private func open(_ url: URL) throws -> Timing {
        OpenTrace.begin(url.lastPathComponent)
        let start = CFAbsoluteTimeGetCurrent()
        var windowTime: Double?
        var previewTime: Double?
        var opened: MarkdownDocument?
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            XCTAssertNil(error)
            opened = document as? MarkdownDocument
            guard let controller = opened?.mainController else { return }
            if controller.window?.isVisible == true, !controller.textView.string.isEmpty {
                windowTime = CFAbsoluteTimeGetCurrent() - start
            }
            if controller.preview.hasShownContent {
                previewTime = CFAbsoluteTimeGetCurrent() - start
            } else {
                controller.preview.onFirstContent = { previewTime = CFAbsoluteTimeGetCurrent() - start }
            }
        }
        XCTAssertTrue(spin(until: { previewTime != nil }, timeout: 10), "preview never rendered")
        if let opened {
            addTeardownBlock { opened.close() }
        }
        return Timing(window: (windowTime ?? .infinity) * 1000, preview: (previewTime ?? .infinity) * 1000)
    }

    func testOpenTimeBudget() throws {
        let dir = try makeTempDirectory()
        let text = Self.sampleDocument()
        var timings: [Timing] = []
        for i in 0..<4 {
            let url = dir.appendingPathComponent("perf-\(i).md")
            try text.write(to: url, atomically: true, encoding: .utf8)
            timings.append(try open(url))
        }
        for (i, t) in timings.enumerated() {
            print(String(format: "OPEN-TIMING #%d (%d KB): window %.1f ms, preview %.1f ms", i, text.utf8.count / 1024, t.window, t.preview))
        }
        // Release builds are held to 200 ms by scripts/measure-open.sh (a release blocker).
        // This Debug, in-process test is a regression guard with headroom for unoptimized code.
        XCTAssertLessThan(timings[0].window, 400, "first document window (fresh process)")
        for t in timings.dropFirst() {
            XCTAssertLessThan(t.window, 250, "document window")
            XCTAssertLessThan(t.preview, 350, "rendered preview")
        }
    }
}
