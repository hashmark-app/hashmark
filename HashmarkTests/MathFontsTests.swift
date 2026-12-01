import AppKit
import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Math is KaTeX's layout in KaTeX's fonts, in the preview, exported HTML, Export as PDF and
/// Print.
final class MathFontsTests: XCTestCase {
    func testFontsAndStylesheets() {
        for name in KaTeXAssets.fontNames {
            XCTAssertGreaterThan(KaTeXAssets.font(named: name)?.count ?? 0, 1_000, name)
        }
        for name in ["KaTeX_Nope-Regular", "../KaTeX_Main-Regular", "preview", "katex.min.js"] {
            XCTAssertNil(KaTeXAssets.font(named: name), "only KaTeX's fonts: \(name)")
        }
        let preview = KaTeXAssets.previewStylesheet
        XCTAssertEqual(preview.components(separatedBy: "@font-face").count - 1, 20)
        XCTAssertEqual(preview.components(separatedBy: "url(md-preview://local/.mdr-katex/KaTeX_").count - 1, 20)
        XCTAssertFalse(preview.contains("fonts/") || preview.contains(".woff)") || preview.contains(".ttf"), "woff2 only, from the preview's scheme")
        let embedded = KaTeXAssets.embeddedStylesheet
        XCTAssertEqual(embedded.components(separatedBy: "url(data:font/woff2;base64,").count - 1, 20)
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false).contains("font-src md-preview:"))
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false, forExport: true).contains("font-src data:"))
        XCTAssertTrue(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false, quickLook: true).contains("font-src data:"))
    }

    /// Exported HTML stands alone: it carries the fonts when it has math, and nothing otherwise.
    func testExportedHTMLCarriesMathFontsOnlyWithMath() {
        let withMath = String(decoding: DocumentWindowController.exportHTMLData(
            body: MarkdownRenderer.render("Euler: $e^{i\\pi}+1=0$").html, title: "m", themeCSS: ""), as: UTF8.self)
        XCTAssertTrue(withMath.contains("url(data:font/woff2;base64,"))
        XCTAssertFalse(withMath.contains("md-preview:"))
        let without = String(decoding: DocumentWindowController.exportHTMLData(
            body: MarkdownRenderer.render("No math here.").html, title: "n", themeCSS: ""), as: UTF8.self)
        XCTAssertFalse(without.contains("@font-face"), "no fonts in a page without math")
    }

    /// Quick Look's page (and the thumbnail's) carries the fonts too: it can load nothing else.
    func testQuickLookPageCarriesMathFonts() {
        let (html, _) = QuickLookHTML.build(markdown: "$$\\frac{a}{b}$$", title: "q.md", directory: nil)
        XCTAssertTrue(html.contains("url(data:font/woff2;base64,"))
        XCTAssertTrue(html.contains("font-src data:"))
        XCTAssertTrue(html.contains("class=\"katex"))
    }

    /// The PDF (Export as PDF) and the printout (File ▸ Print) use KaTeX's fonts for the math.
    func testExportPDFAndPrintUseKaTeXFonts() throws {
        let dir = try makeTempDirectory()
        let url = dir.appendingPathComponent("Math.md")
        try "# Math\n\n$$\nh(t) = Z_0 + \\sum_{i=1}^{n} f_i H_i \\cos(\\omega_i t)\n$$\n".write(to: url, atomically: true, encoding: .utf8)
        let document = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        document.makeWindowControllers()
        document.showWindows()
        defer { document.close() }
        let controller = try XCTUnwrap(document.mainController)
        XCTAssertTrue(spin(until: { controller.preview.hasShownContent }, timeout: 15))

        let exported = dir.appendingPathComponent("export.pdf")
        var exportedOK: Bool?
        controller.exportPDF(to: exported) { exportedOK = $0 }
        XCTAssertTrue(spin(until: { exportedOK != nil }, timeout: 60))
        XCTAssertTrue(fontNames(inPDF: exported).contains { $0.contains("KaTeX_") }, "export: \(fontNames(inPDF: exported))")

        let printed = dir.appendingPathComponent("print.pdf")
        var printedOK: Bool?
        let delegate = PrintDone { printedOK = $0 }
        document.preparePrint {
            guard let operation = try? document.printOperation(withSettings: [.jobDisposition: NSPrintInfo.JobDisposition.save,
                                                                              .jobSavingURL: printed]) else { printedOK = false; return }
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.runModal(for: controller.window!, delegate: delegate,
                               didRun: #selector(PrintDone.didRun(_:success:contextInfo:)), contextInfo: nil)
        }
        XCTAssertTrue(spin(until: { printedOK != nil }, timeout: 60))
        XCTAssertTrue(fontNames(inPDF: printed).contains { $0.contains("KaTeX_") }, "print: \(fontNames(inPDF: printed))")
    }

    /// The names of the fonts a PDF embeds (its /BaseFont entries).
    private func fontNames(inPDF url: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        var names: Set<String> = []
        for part in text.components(separatedBy: "/BaseFont /").dropFirst() {
            names.insert(String(part.prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" }))
        }
        return names
    }
}

private final class PrintDone: NSObject {
    let completion: (Bool) -> Void
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }
    @objc func didRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { self.completion(success) }
    }
}
