import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// Code highlighting, math, diagrams, GitHub alerts, emoji, front matter, outline.
final class ExtrasRenderingTests: XCTestCase {

    private func html(_ markdown: String) -> String { MarkdownRenderer.render(markdown).html }

    // MARK: Code highlighting

    func testFencedCodeIsHighlighted() {
        let out = html("```swift\nlet x = \"<b>\" // hi\n```")
        XCTAssertTrue(out.contains(#"<code class="language-swift hljs">"#), out)
        XCTAssertTrue(out.contains(#"<span class="hljs-keyword">let</span>"#), out)
        XCTAssertTrue(out.contains("&lt;b&gt;"), out)
        XCTAssertFalse(out.contains("<b>"), out)
        XCTAssertTrue(out.contains(#"<pre data-line="1">"#), out)
    }

    func testCodeWithoutOrWithUnknownLanguageIsPlain() {
        XCTAssertFalse(html("```\nlet x = 1\n```").contains("hljs"))
        XCTAssertFalse(html("```nosuchlanguage\nlet x = 1\n```").contains("hljs"))
        XCTAssertFalse(html("    let x = 1\n").contains("hljs"))
    }

    func testHighlightValidatorRejectsAnythingUnexpected() {
        XCTAssertEqual(ScriptEngine.validateHighlightHTML(#"<span class="hljs-keyword">let</span> x &amp;&lt;"#),
                       #"<span class="hljs-keyword">let</span> x &amp;&lt;"#)
        for bad in [#"<img src=x onerror=alert(1)>"#, #"<span class="hljs-a" onclick="x">a</span>"#,
                    #"<span class="x">a</span>"#, "<span class=\"hljs-a\">unbalanced", "</span>", "a > b",
                    "&#106;avascript", #"<span class="hljs-a"><script>x</script></span>"#,
                    #"<span class="hljs-a&quot;">a</span>"#] {
            XCTAssertNil(ScriptEngine.validateHighlightHTML(bad), bad)
        }
    }

    func testHighlightingHostileCodeStaysText() {
        let out = html("```html\n<script>alert(1)</script><img src=x onerror=alert(1)>\n```")
        XCTAssertTrue(out.contains("hljs"), out)
        XCTAssertFalse(out.contains("<script"), out)
        XCTAssertFalse(out.contains("<img"), out)
    }

    // MARK: Math

    func testInlineAndDisplayMath() {
        let out = html("Euler: $e^{i\\pi}+1=0$ done.\n\n$$\n\\frac{a}{b}\n$$\n")
        // KaTeX's layout, with its MathML (for VoiceOver) inside.
        XCTAssertTrue(out.contains(#"<span class="mdr-math"><span class="katex"><span class="katex-mathml"><math xmlns="http://www.w3.org/1998/Math/MathML">"#), out)
        XCTAssertTrue(out.contains(#"<span class="mdr-math mdr-math-display"><span class="katex-display"><span class="katex"><span class="katex-mathml"><math xmlns="http://www.w3.org/1998/Math/MathML" display="block">"#), out)
        XCTAssertTrue(out.contains(#"<span class="katex-html" aria-hidden="true">"#), out)
        XCTAssertTrue(out.contains("<mfrac>"), out)
        XCTAssertFalse(out.contains("$"), out)
        XCTAssertFalse(out.contains("annotation"), out)
        XCTAssertFalse(out.contains("mdrm"), out)
        XCTAssertFalse(out.contains("mdrc"), out)
    }

    func testMathBlockKeepsLineNumbers() {
        let rendered = MarkdownRenderer.render("$$\na +\nb\n$$\n\n- [ ] task\n\n# After\n")
        XCTAssertEqual(rendered.taskLines, [6])
        XCTAssertEqual(rendered.headings.map(\.line), [8])
        XCTAssertTrue(rendered.html.contains(#"data-task-line="6""#))
    }

    func testDollarsThatAreNotMath() {
        XCTAssertFalse(html("It costs $5 and $10.").contains("<math"))
        XCTAssertFalse(html("Code `$x$` here").contains("<math"))
        XCTAssertFalse(html("Escaped \\$x\\$ here").contains("<math"))
        XCTAssertFalse(html("```\n$x$\n```").contains("<math"))
        XCTAssertFalse(html("$ x $").contains("<math"))
        XCTAssertTrue(html("Price is $5 but $x$ is math").contains("<math"))
    }

    func testMathFenceAndQuotedMath() {
        XCTAssertTrue(html("```math\n\\sqrt{2}\n```").contains("<msqrt>"))
        XCTAssertTrue(html("> $$\n> x^2\n> $$\n").contains("<msup>"))
    }

    func testBadMathShowsSourceAsError() {
        let out = html("Broken: $\\frac{a$ end")
        XCTAssertTrue(out.contains(#"<code class="mdr-math-error""#), out)
        XCTAssertTrue(out.contains("\\frac{a"), out)
    }

    func testMathCannotInjectLinksOrStyles() {
        let out = html(#"$\href{javascript:alert(1)}{x} \htmlStyle{color:red}{y} \url{https://evil.example}$"#)
        XCTAssertFalse(out.contains("javascript:alert"), out)
        XCTAssertFalse(out.contains("href="), out)
        XCTAssertFalse(out.contains("color:red"), "\\htmlStyle's style isn't applied: \(out)")
        // KaTeX's own layout styles only: allowed properties, plain values.
        for match in out.components(separatedBy: "style=\"").dropFirst() {
            let style = String(match.prefix { $0 != "\"" })
            XCTAssertEqual(KaTeXHTMLSanitizer.cleanStyle(style), style, "style left as is: \(style)")
            XCTAssertFalse(style.lowercased().contains("url("), style)
        }
        let tags = out.components(separatedBy: "<").dropFirst().map { $0.prefix { $0.isLetter || $0 == "-" } }
        let allowed = MathMLSanitizer.allowedTags.union(["span", "code", "p", "svg", "path", "line"])
        for tag in tags where !tag.isEmpty { XCTAssertTrue(allowed.contains(String(tag)), "unexpected <\(tag)> in \(out)") }
    }

    /// KaTeX's HTML is rebuilt from an allowlist (the TeX comes from the document).
    func testKaTeXHTMLSanitizerAllowlist() throws {
        let hostile = """
            <span class="katex"><span class="katex-html mdr-editing markdown-alert hljs-keyword mord" aria-hidden="true" onclick="x()"             style="height:1em;background:url(https://evil.example/x.png);color:red;position:fixed;width:expression(alert(1));margin-left:-0.1667em;color:rgb(1, 2, 3)">            <a href="https://evil.example">link</a><img src="x" onerror="y()"/><script>alert(1)</script>            <svg xmlns="http://www.w3.org/2000/svg" width="400em" height="1.08em" viewBox="0 0 400000 1080" onload="z()"             preserveAspectRatio="xMinYMin slice"><path d="M95 702c-2.7 0-7.17-2.7-13.5-8z"/><path d="javascript:alert(1)"/>            <line x1="0" y1="0" x2="100%" y2="0" stroke-width="0.04em"/><foreignObject><div>f</div></foreignObject></svg></span></span>
            """
        let out = try XCTUnwrap(KaTeXHTMLSanitizer.sanitize(hostile, display: false))
        // KaTeX's own: geometry, colors (\\color{red} is KaTeX's to emit), relative/absolute position.
        XCTAssertTrue(out.contains(#"<span class="katex-html mord" style="height:1em;color:red;margin-left:-0.1667em;color:rgb(1, 2, 3)" aria-hidden="true">"#), out)
        for gone in ["mdr-editing", "markdown-alert", "hljs", "onclick", "onerror", "onload", "url(", "expression", "<a", "href",
                     "<img", "<script", "alert(1)", "<foreignObject", "<div", "fixed"] {
            XCTAssertFalse(out.contains(gone), "\(gone) in \(out)")
        }
        XCTAssertTrue(out.contains(#"<path d="M95 702c-2.7 0-7.17-2.7-13.5-8z">"#), out)
        XCTAssertTrue(out.contains(#"viewBox="0 0 400000 1080""#) && out.contains(#"preserveAspectRatio="xMinYMin slice""#), out)
        XCTAssertTrue(out.contains("link") && out.contains("f"), "text inside dropped elements is kept: \(out)")
    }

    func testMathMLSanitizerAllowlist() {
        let raw = #"<span class="katex"><math xmlns="http://www.w3.org/1998/Math/MathML" href="javascript:x" onclick="y"><semantics><mrow><mi mathvariant="normal" style="color:red">x</mi><maction actiontype="toggle"><mi>z</mi></maction><mtext><img src="x"/></mtext></mrow><annotation encoding="application/x-tex">x</annotation></semantics></math></span>"#
        let out = MathMLSanitizer.sanitize(raw, display: false)
        XCTAssertEqual(out, #"<math xmlns="http://www.w3.org/1998/Math/MathML"><semantics><mrow><mi mathvariant="normal">x</mi><mtext></mtext></mrow></semantics></math>"#)
    }

    // MARK: GitHub alerts

    func testAlerts() {
        let out = html("> [!NOTE]\n> Useful **info**.\n")
        XCTAssertTrue(out.contains(#"<div class="markdown-alert markdown-alert-note" data-line="1"><p class="markdown-alert-title">Note</p>"#), out)
        XCTAssertTrue(out.contains("Useful <strong>info</strong>."), out)
        XCTAssertFalse(out.contains("[!NOTE]"), out)
        XCTAssertFalse(out.contains("<blockquote"), out)

        for type in ["TIP", "IMPORTANT", "WARNING", "CAUTION", "warning"] {
            XCTAssertTrue(html("> [!\(type)]\n>\n> Paragraph\n").contains("markdown-alert-\(type.lowercased())"), type)
        }
        let separate = html("> [!TIP]\n>\n> Para\n")
        XCTAssertFalse(separate.contains("<p></p>"), separate)

        XCTAssertTrue(html("> [!NOTE] same line\n").contains("<blockquote"))
        XCTAssertTrue(html("> [!UNKNOWN]\n> x\n").contains("<blockquote"))
        XCTAssertTrue(html("> plain quote\n").contains("<blockquote"))
    }

    // MARK: Emoji

    func testEmojiShortcodes() {
        let out = html(":rocket: launch :+1: and `:rocket:` and 10:30:00 and :notanemoji:")
        XCTAssertTrue(out.contains("🚀 launch 👍"), out)
        XCTAssertTrue(out.contains("<code>:rocket:</code>"), out)
        XCTAssertTrue(out.contains("10:30:00"), out)
        XCTAssertTrue(out.contains(":notanemoji:"), out)
        XCTAssertGreaterThan(Emoji.table.count, 1500)
    }

    // MARK: Front matter

    func testFrontMatterTable() {
        let rendered = MarkdownRenderer.render("---\ntitle: \"Hello\"\ntags: a, b\n---\n# Doc\n", options: RenderOptions(showFrontMatter: true))
        XCTAssertTrue(rendered.html.hasPrefix(#"<table class="mdr-front-matter mdr-fm" data-line="1""#), rendered.html)
        XCTAssertTrue(rendered.html.contains("<th scope=\"row\">title</th><td>Hello</td>"), rendered.html)
        XCTAssertTrue(rendered.html.contains("<th scope=\"row\">tags</th><td>a, b</td>"), rendered.html)
        XCTAssertFalse(rendered.html.contains("<hr"), rendered.html)
        XCTAssertEqual(rendered.headings, [OutlineHeading(level: 1, title: "Doc", line: 5, anchor: "doc")])
    }

    func testComplexFrontMatterBecomesTableWithEscapedList() {
        let out = MarkdownRenderer.render("---\nlist:\n  - <script>x</script>\n---\nBody\n", options: RenderOptions(showFrontMatter: true)).html
        XCTAssertTrue(out.contains("mdr-fm"), out)
        XCTAssertTrue(out.contains("mdr-fm-chip"), "list items become chips: \(out)")
        XCTAssertFalse(out.contains("<script"), out)
    }

    func testFrontMatterHiddenByDefault() {
        let rendered = MarkdownRenderer.render("---\ntitle: Hello\n---\n# Doc\n\n- [ ] task\n")
        XCTAssertTrue(rendered.html.hasPrefix(#"<h1 data-line="4" id="doc">Doc</h1>"#), "the H1 comes first: \(rendered.html)")
        XCTAssertFalse(rendered.html.contains("title"))
        XCTAssertEqual(rendered.taskLines, [6], "line numbers still match the source")
        let (quickLook, _) = QuickLookHTML.build(markdown: "---\ntitle: Hello\n---\n# Doc\n", title: "t", directory: nil)
        // The page's stylesheet always names the table's classes, so look for the table itself.
        XCTAssertFalse(quickLook.contains(#"<table class="mdr-front-matter"#))
        XCTAssertFalse(quickLook.contains("Hello"))
    }

    func testThematicBreakIsNotFrontMatter() {
        let out = html("---\nJust text\n---\n")
        XCTAssertFalse(out.contains("mdr-front-matter"), out)
    }

    // MARK: Outline

    func testOutlineHeadings() {
        let rendered = MarkdownRenderer.render("# One\n\ntext\n\n## Two $x$\n\nSetext\n---\n\n<h3>raw</h3>\n\n```\n# not a heading\n```\n")
        XCTAssertEqual(rendered.headings.map(\.title), ["One", "Two x", "Setext"])
        XCTAssertEqual(rendered.headings.map(\.level), [1, 2, 2])
        XCTAssertEqual(rendered.headings.map(\.line), [1, 5, 7])
        XCTAssertEqual(rendered.headings.map(\.anchor), ["one", "two-x", "setext"])
    }

    // MARK: Diagrams

    func testMermaidUsesCacheOrIsPending() {
        let source = "graph TD; A-->B; \(UUID().uuidString)\n"
        let markdown = "```mermaid\n\(source)```\n"
        var rendered = MarkdownRenderer.render(markdown)
        XCTAssertEqual(rendered.pendingDiagrams, [source])
        XCTAssertTrue(rendered.html.contains("mdr-diagram-pending"), rendered.html)

        DiagramCache.shared.store(.rendered(light: "data:image/svg+xml;base64,AAA", dark: "data:image/svg+xml;base64,BBB"), for: source)
        rendered = MarkdownRenderer.render(markdown)
        XCTAssertEqual(rendered.pendingDiagrams, [])
        XCTAssertTrue(rendered.html.contains(#"<img class="mdr-diagram-light" alt="Diagram" src="data:image/svg+xml;base64,AAA">"#), rendered.html)

        DiagramCache.shared.store(.failed("Parse error <b>"), for: source)
        rendered = MarkdownRenderer.render(markdown)
        XCTAssertTrue(rendered.html.contains("Diagram error: Parse error &lt;b&gt;"), rendered.html)
    }

    func testAuthorCannotUseSVGDataImages() {
        let out = html(#"<img class="mdr-diagram-light" src="data:image/svg+xml;base64,PHN2Zz4=">"#)
        XCTAssertFalse(out.contains("svg"), out)
        XCTAssertFalse(out.contains("mdr-diagram"), out)
    }
}

/// Mermaid rendering in the real hidden web view, shown in a real preview.
final class DiagramRenderingTests: XCTestCase {

    func testMermaidRendersToInertSVGImage() throws {
        let source = "graph TD\n  A[Start] --> B{Choice}\n  B -->|yes| C[Done \(UUID().uuidString.prefix(4))]\n"
        var done = false
        MermaidRenderer.shared.render([source]) { done = true }
        XCTAssertTrue(spin(until: { done }, timeout: 40), "Mermaid never finished")
        guard case .rendered(let light, let dark)? = DiagramCache.shared.entry(for: source) else {
            return XCTFail("Not rendered: \(String(describing: DiagramCache.shared.entry(for: source)))")
        }
        for url in [light, dark] {
            XCTAssertTrue(url.hasPrefix("data:image/svg+xml;base64,"))
            let svg = String(decoding: Data(base64Encoded: String(url.dropFirst("data:image/svg+xml;base64,".count)))!, as: UTF8.self)
            XCTAssertTrue(svg.contains("<svg"), svg)
            XCTAssertTrue(svg.contains("Start"), "label text missing")
            XCTAssertFalse(svg.contains("<script"))
        }

        let harness = PreviewHarness()
        harness.load(MarkdownRenderer.render("```mermaid\n\(source)```\n").html, in: self)
        XCTAssertTrue(spin(until: {
            (harness.eval("const i = document.querySelector('img.mdr-diagram-light'); return !!i && i.complete && i.naturalWidth > 50;", in: self) as? Bool) == true
        }, timeout: 10), "Diagram image did not display")
    }

    func testInvalidMermaidReportsError() {
        let source = "this is not a diagram \(UUID().uuidString)\n"
        var done = false
        MermaidRenderer.shared.render([source]) { done = true }
        XCTAssertTrue(spin(until: { done }, timeout: 40))
        guard case .failed(let message)? = DiagramCache.shared.entry(for: source) else {
            return XCTFail("Expected failure, got \(String(describing: DiagramCache.shared.entry(for: source)))")
        }
        XCTAssertFalse(message.isEmpty)
    }

    func testMathDisplaysAsMathML() {
        let harness = PreviewHarness()
        harness.load(MarkdownRenderer.render("$$\\frac{1}{2}$$").html, in: self)
        let height = harness.eval("const m = document.querySelector('math'); return m ? m.getBoundingClientRect().height : 0;", in: self) as? Double
        XCTAssertGreaterThan(height ?? 0, 10, "MathML did not lay out")
    }
}

/// Local video served by the preview's scheme handler, with byte ranges.
final class LocalVideoTests: XCTestCase {

    func testRangeParsing() {
        XCTAssertEqual(PreviewSchemeHandler.parseRange("bytes=0-1", size: 10), 0..<2)
        XCTAssertEqual(PreviewSchemeHandler.parseRange("bytes=5-", size: 10), 5..<10)
        XCTAssertEqual(PreviewSchemeHandler.parseRange("bytes=-3", size: 10), 7..<10)
        XCTAssertEqual(PreviewSchemeHandler.parseRange("bytes=8-100", size: 10), 8..<10)
        XCTAssertNil(PreviewSchemeHandler.parseRange("bytes=10-", size: 10))
        XCTAssertNil(PreviewSchemeHandler.parseRange("bytes=5-2", size: 10))
        XCTAssertNil(PreviewSchemeHandler.parseRange("items=0-1", size: 10))
        XCTAssertNil(PreviewSchemeHandler.parseRange(nil, size: 10))
    }

    func testServableVideoFiles() throws {
        let dir = try makeTempDirectory()
        try Data([0, 1]).write(to: dir.appendingPathComponent("a.mov"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("secret.txt"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("b.mp4"),
                                                   withDestinationURL: dir.appendingPathComponent("secret.txt"))
        func url(_ path: String) -> URL { URL(string: "md-preview://local" + path)! }
        XCTAssertNotNil(PreviewSchemeHandler.servableFile(for: url(dir.path + "/a.mov"), allowsLocalFiles: true))
        XCTAssertNil(PreviewSchemeHandler.servableFile(for: url(dir.path + "/b.mp4"), allowsLocalFiles: true))
    }

    func testLocalVideoPlaysEvenWithRemoteMediaOff() throws {
        let dir = try makeTempDirectory()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try TestMovie.make(at: dir.appendingPathComponent("assets/clip.mp4"))
        let harness = PreviewHarness(allowRemoteImages: false, directory: dir)
        harness.load(MarkdownRenderer.render("![clip](assets/clip.mp4)").html, in: self)
        var info: [String: Any] = [:]
        let loaded = spin(until: {
            info = (harness.eval("""
                const v = document.querySelector('video');
                return { ready: v.readyState, w: v.videoWidth, display: getComputedStyle(v).display,
                         paused: v.paused, error: v.error ? v.error.code : 0 };
                """, in: self) as? [String: Any]) ?? [:]
            return (info["ready"] as? Int ?? 0) >= 1
        }, timeout: 20)
        XCTAssertTrue(loaded, "Local video never loaded: \(info)")
        XCTAssertEqual(info["w"] as? Int, 64)
        XCTAssertEqual(info["display"] as? String, "block")
        XCTAssertEqual(info["paused"] as? Bool, true)
    }
}

final class TypographyTests: XCTestCase {
    func testSmartPunctuationInProseOnly() {
        let out = MarkdownRenderer.render("\"Quoted\" -- it's a test --- right...\n\n`\"code\" -- stays`\n").html
        XCTAssertTrue(out.contains("“Quoted” – it’s a test — right…"), out)
        XCTAssertTrue(out.contains("<code>&quot;code&quot; -- stays</code>") || out.contains("<code>\"code\" -- stays</code>"), out)
    }
}

final class TableEditorTests: XCTestCase {
    private let doc = "Intro\n\n| Name | Qty |\n|:-----|----:|\n| Apple | 3 |\n| `a|b` | x\\|y |\n\nAfter\n"

    private func apply(_ edit: (range: NSRange, replacement: String)?, _ text: String) -> String {
        guard let edit else { return text }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    func testParseCells() {
        XCTAssertEqual(TableEditor.cells(of: "| a | `b|c` | d\\|e |"), ["a", "`b|c`", "d\\|e"])
        XCTAssertEqual(TableEditor.cells(of: "a | b"), ["a", "b"])
        let table = TableEditor.table(atLine: 3, in: doc)
        XCTAssertEqual(table?.alignments, [.left, .right])
        XCTAssertEqual(table?.rows.count, 3)
        XCTAssertNil(TableEditor.table(atLine: 1, in: doc))
    }

    func testCellSourceAndEdit() {
        XCTAssertEqual(TableEditor.cellSource(line: 3, row: 0, column: 1, in: doc), "Qty")
        XCTAssertEqual(TableEditor.cellSource(line: 3, row: 2, column: 1, in: doc), "x|y")
        XCTAssertNil(TableEditor.cellSource(line: 3, row: 9, column: 0, in: doc))
        let edited = apply(TableEditor.setCell(line: 3, row: 1, column: 0, to: "Banana **split**", in: doc), doc)
        let tableLines = edited.components(separatedBy: "\n").filter { $0.hasPrefix("|") }
        XCTAssertEqual(tableLines.count, 4)
        XCTAssertEqual(Set(tableLines.map(\.count)).count, 1, "columns stay aligned:\n\(edited)")
        XCTAssertEqual(tableLines[1], "| :--------------- | ---: |")
        XCTAssertEqual(tableLines[2], "| Banana **split** |    3 |")
        XCTAssertEqual(TableEditor.cellSource(line: 3, row: 1, column: 0, in: edited), "Banana **split**")
        XCTAssertTrue(edited.hasPrefix("Intro\n\n|") && edited.hasSuffix("|\n\nAfter\n"))
        let piped = apply(TableEditor.setCell(line: 3, row: 1, column: 1, to: "1|2", in: doc), doc)
        XCTAssertTrue(piped.contains("| 1\\|2 |"), piped)
        XCTAssertTrue(MarkdownRenderer.render(edited).html.contains("<strong>split</strong>"))
    }

    func testAddRow() {
        let added = apply(TableEditor.addRow(line: 3, in: doc), doc)
        XCTAssertEqual(TableEditor.table(atLine: 3, in: added)?.rows.count, 4)
        let lines = added.components(separatedBy: "\n").filter { $0.hasPrefix("|") }
        XCTAssertEqual(lines.last, "|       |      |")
        XCTAssertEqual(Set(lines.map(\.count)).count, 1)
    }
}

final class QuickLookTests: XCTestCase {
    func testPreviewHTMLAttachesLocalImagesAndBlocksNetwork() throws {
        let dir = try makeTempDirectory()
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("images"), withIntermediateDirectories: true)
        try RecordingHTTPServer.png.write(to: dir.appendingPathComponent("images/a b.png"))
        let markdown = "# Title\n\n![local](images/a%20b.png) ![remote](https://example.com/x.png) ![missing](nope.png)\n\n<script>alert(1)</script>"
        let (html, attachments) = QuickLookHTML.build(markdown: markdown, title: "t.md", directory: dir)
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments["img0"]?.data, RecordingHTTPServer.png)
        XCTAssertTrue(html.contains(#"src="cid:img0""#), html)
        XCTAssertTrue(html.contains(#"src="https://example.com/x.png""#), "kept, but the CSP blocks it")
        let csp = PreviewTemplate.contentSecurityPolicy(allowRemoteImages: true, quickLook: true)
        XCTAssertTrue(csp.contains("img-src cid: data:;"), "no network in Quick Look, even if remote images are on in the app")
        XCTAssertTrue(csp.contains("media-src 'none'"))
        XCTAssertTrue(csp.contains("script-src 'none'"))
        XCTAssertTrue(html.contains(HTMLSanitizer.escapeAttribute(PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false, quickLook: true))))
        XCTAssertFalse(html.contains("<script>alert"))
    }

    func testThumbnailText() {
        let text = MarkdownThumbnail.attributedText(for: "---\ntitle: x\n---\n# Hello :rocket:\n\n- [x] Done **well**\n| a | b |\n|---|---|\n| 1 | 2 |\n> [!WARNING]\n").string
        XCTAssertEqual(text, "Hello 🚀\n\n☑︎ Done well\na    b\n1    2\nWarning\n\n")
    }
}
