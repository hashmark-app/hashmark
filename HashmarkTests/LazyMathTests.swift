import AppKit
import PDFKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Every math expression renders: the first ones with the page, the rest as they near the
/// screen (preview), or all at once for export and print.
final class LazyMathTests: XCTestCase {

    private func mathDocument(count: Int) -> String {
        var text = "# Math\n\n"
        for i in 1...count {
            text += "Expression \(i): $x_{\(i)} = \\frac{\(i)}{2}$ and more text.\n\n"
            if i % 50 == 0 { text += "$$\n\\int_0^{\(i)} t\\,dt\n$$\n\n" }
        }
        return text + "LASTMATH $y_{last} = \\sqrt{\(count)}$\n"
    }

    func testEveryExpressionIsMathNoMatterHowMany() {
        let text = mathDocument(count: 2_600)
        let pre = MarkdownPreprocessor.process(text)
        XCTAssertEqual(pre.math.count, 2_600 + 2_600 / 50 + 1, "no cap: every expression is math")
        let html = MarkdownRenderer.renderSafely(text).html
        XCTAssertFalse(html.contains("\\frac"), "no TeX left as text")
        XCTAssertFalse(html.contains("mdr-math-pending"), "all rendered without a limit")
    }

    func testPlaceholdersPastTheLimitResolveToTheSameMarkup() {
        let text = mathDocument(count: 120)
        let eager = MarkdownRenderer.renderSafely(text).html
        let lazy = MarkdownRenderer.renderSafely(text, options: RenderOptions(eagerMathLimit: 10)).html
        XCTAssertTrue(lazy.contains("mdr-math-pending"))
        let visibleText = lazy.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        XCTAssertFalse(visibleText.contains("\\frac"), "TeX is only in the placeholder's attribute, never shown as text")
        XCTAssertEqual(HTMLSanitizer.resolvingMath(in: lazy), eager)
        // Print and PDF ask KaTeX for HTML only on math the preview has not rendered yet.
        // Math already rendered keeps its MathML: dropping it changes pagination.
        let printed = HTMLSanitizer.resolvingMath(in: lazy, output: "html")
        XCTAssertTrue(printed.contains("class=\"katex\""), "the painted math is still KaTeX")
        XCTAssertTrue(printed.contains("katex-html"), "the visible layout markup stays")
        XCTAssertNotEqual(printed, eager)
        XCTAssertTrue(eager.contains("katex-mathml"), "math the preview already rendered keeps its MathML")
        XCTAssertEqual(HTMLSanitizer.resolvingMath(in: eager, output: "html"), eager)
        let one = HTMLSanitizer.mathMarkup("x_{1} = \\frac{1}{2}", display: false, output: "html")
        XCTAssertFalse(one.contains("katex-mathml"), "export math is HTML only")
        XCTAssertFalse(one.contains("<math"), "no MathML element in export math")
        XCTAssertTrue(one.contains("katex-html"), "the painted layout stays")
        // The same TeX inline and on its own line are cached apart in export math too.
        let inline = HTMLSanitizer.mathMarkup("y^{2}", display: false, output: "html")
        let display = HTMLSanitizer.mathMarkup("y^{2}", display: true, output: "html")
        XCTAssertFalse(inline.contains("katex-display"), "inline export math stays inline")
        XCTAssertTrue(display.contains("katex-display"), "display export math stays on its own line")
        // Attribute escaping round-trips awkward TeX.
        let odd = "a<b \\text{\"q\" & 'p'} `c`"
        let placeholder = HTMLSanitizer.mathPlaceholder(odd, display: false)
        XCTAssertEqual(HTMLSanitizer.resolvingMath(in: placeholder), HTMLSanitizer.mathMarkup(odd, display: false))
    }

    /// In a window, math far down the page renders once it comes near the screen.
    func testPreviewRendersMathAsItNearsTheScreen() throws {
        let text = mathDocument(count: 1_500)
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("Math.md")
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock { document.close() }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.hasShownRender && controller.preview.hasShownContent }, timeout: 120))
        func evaluate(_ script: String) -> Any? {
            var result: Any?
            var done = false
            controller.preview.evaluateInBridgeWorld(script) { result = try? $0.get(); done = true }
            _ = spin(until: { done })
            return result
        }
        let pendingAtStart = evaluate("return document.querySelectorAll('.mdr-math-pending').length") as? Int ?? 0
        XCTAssertGreaterThan(pendingAtStart, 100, "math past the first 1,000 waits for the screen")
        _ = evaluate("window.scrollTo(0, document.body.scrollHeight); return true")
        XCTAssertTrue(spin(until: {
            (evaluate("const m = document.getElementById('mdr-content').lastElementChild.querySelector('.mdr-math'); return !!(m && m.querySelector('math'))") as? Bool) == true
        }, timeout: 20), "the last expression rendered once scrolled to")
        let pendingNearEnd = evaluate("""
            let n = 0; for (const e of document.querySelectorAll('.mdr-math-pending')) {
              const r = e.getBoundingClientRect(); if (r.bottom > -innerHeight && r.top < 2 * innerHeight) n++; }
            return n;
            """) as? Int
        XCTAssertEqual(pendingNearEnd, 0, "nothing on or near the screen left unrendered")
    }

    /// Export as PDF renders every expression, including those the preview hasn't reached.
    func testExportRendersAllMath() throws {
        let text = mathDocument(count: 1_300)
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("MathExport.md")
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        addTeardownBlock { document.close() }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.hasShownRender }, timeout: 120))
        var html: String?
        controller.renderForExport { html = $0 }
        XCTAssertTrue(spin(until: { html != nil }, timeout: 60))
        XCTAssertFalse(html!.contains("mdr-math-pending"))
        let pdfURL = dir.appendingPathComponent("MathExport.pdf")
        var ok: Bool?
        controller.exportPDF(to: pdfURL) { ok = $0 }
        XCTAssertTrue(spin(until: { ok != nil }, timeout: 120))
        XCTAssertEqual(ok, true)
        let pdf = try XCTUnwrap(PDFDocument(url: pdfURL))
        let lastPage = pdf.page(at: pdf.pageCount - 1)?.string ?? ""
        XCTAssertTrue(lastPage.contains("LASTMATH"))
        XCTAssertFalse(lastPage.contains("sqrt"), "the last expression is rendered, not TeX")
        XCTAssertFalse((pdf.string ?? "").contains("\\frac"))
    }
}
