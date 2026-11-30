// Stage-by-stage rendering benchmark (not shipped; see docs/benchmarks.md).
//
//   HashmarkBench <work-dir> <path/to/mermaid.min.js>
//
// Generates 10 KB, 1 MB and 10 MB documents (paragraphs, lists, tasks, tables, code
// in several languages, inline and display math, Mermaid diagrams), then times every
// stage the app runs to show a document: preprocessing + cmark-gfm parse, sanitizing,
// highlight.js, KaTeX, inserting the HTML into a locked-down web view, layout, and
// Mermaid. "Cold" = the first document in a fresh process (script engines and web
// processes start); "warm" = a second, different document of the same size.
import AppKit
import Darwin
import HashmarkCore
import WebKit

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: HashmarkBench <work-dir> <mermaid.min.js>"); exit(2) }
let workDir = URL(fileURLWithPath: args[1])
let mermaidPath = URL(fileURLWithPath: args[2])
try? FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

func now() -> Double { CFAbsoluteTimeGetCurrent() }
func ms(_ start: Double) -> Double { (now() - start) * 1000 }

// Watchdog: every stage gets at most `stageCap` seconds. A stage that runs longer is
// reported by name and the run stops, so a hang or a superlinear stage can't run for hours.
let stageCap = Double(ProcessInfo.processInfo.environment["BENCH_STAGE_CAP"] ?? "") ?? 60
let verbose = ProcessInfo.processInfo.environment["BENCH_VERBOSE"] == "1"
/// BENCH_SIZES=10000000 limits the run to the given sizes (comma-separated bytes).
let onlySizes = Set((ProcessInfo.processInfo.environment["BENCH_SIZES"] ?? "").split(separator: ",").compactMap { Int($0) })
let watchdogLock = NSLock()
var currentStage = "start"
var stageStarted = now()
func begin(_ name: String) -> Double {
    watchdogLock.lock(); currentStage = name; stageStarted = now(); watchdogLock.unlock()
    if verbose { FileHandle.standardError.write("STAGE \(name)\n".data(using: .utf8)!) }
    return stageStarted
}
Thread.detachNewThread {
    while true {
        Thread.sleep(forTimeInterval: 1)
        watchdogLock.lock(); let name = currentStage, elapsed = now() - stageStarted; watchdogLock.unlock()
        if elapsed > stageCap {
            print(String(format: "WATCHDOG: stage '%@' exceeded %.0f s (%.0f s); stopping", name, stageCap, elapsed))
            exit(3)
        }
    }
}

func footprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

// MARK: Documents

func document(bytes target: Int, variant: Int) -> String {
    var out = "---\ntitle: Benchmark \(variant)\n---\n# Benchmark document \(variant)\n\n"
    var i = 0
    var diagrams = 0
    let maxDiagrams = target <= 20_000 ? 1 : (target <= 2_000_000 ? 5 : 10)
    while out.utf8.count < target {
        i += 1
        out += "## Section \(i)\n\n"
        out += "Paragraph \(i).\(variant) with **bold**, _italic_, `inline code`, a [link](https://example.com/\(i)) and :rocket:. "
        out += "Inline math $x_{\(i)} = \\frac{\(i + variant)}{\(i + 1)}$ sits in the text. "
        out += String(repeating: "More ordinary prose to make the section a realistic length. ", count: 3) + "\n\n"
        out += "- [ ] task \(i).\(variant)\n- [x] done \(i)\n- plain item with `code`\n\n"
        if i % 3 == 0 {
            let lang = ["swift", "javascript", "python", "rust", "json"][i % 5]
            out += "```\(lang)\n"
            for line in 0..<12 { out += "let value\(line)_\(i) = compute(\(line), \(variant)) // comment \(line)\n" }
            out += "```\n\n"
        }
        if i % 4 == 0 { out += "| Name | Value | Notes |\n| --- | ---: | :--- |\n| a\(i) | \(i * variant) | x |\n| b\(i) | \(i + variant) | y |\n\n" }
        if i % 6 == 0 { out += "$$\n\\int_0^{\(i)} x^{\(variant + 1)}\\,dx = \\frac{\(i)^{\(variant + 2)}}{\(variant + 2)}\n$$\n\n" }
        if i % 8 == 0 { out += "> [!NOTE]\n> Section \(i) note.\n\n" }
        if diagrams < maxDiagrams && (i % 7 == 0 || target <= 20_000) {
            diagrams += 1
            out += "```mermaid\ngraph LR\n  A\(i)[Write \(variant)] --> B\(i){Review}\n  B\(i) -->|ok| C\(i)[Ship]\n  B\(i) -->|no| A\(i)\n```\n\n"
        }
    }
    return out
}

// MARK: Web view helpers

final class Waiter: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
}

func spin(until condition: () -> Bool, timeout: Double = 120) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001)) }
}

func evaluate(_ webView: WKWebView, _ script: String, _ arguments: [String: Any] = [:], world: WKContentWorld) -> Any? {
    var result: Result<Any, Error>?
    webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: world) { result = $0 }
    spin(until: { result != nil })
    if case .failure(let error) = result { print("JS error: \(error)") }
    return try? result?.get()
}

func makePreview() -> (WKWebView, WKContentWorld, NSWindow) {
    let configuration = WKWebViewConfiguration()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    configuration.websiteDataStore = .nonPersistent()
    let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 1000), configuration: configuration)
    let window = NSWindow(contentRect: webView.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = webView
    let waiter = Waiter()
    webView.navigationDelegate = waiter
    webView.loadHTMLString(PreviewTemplate.html(allowRemoteImages: false), baseURL: nil)
    spin(until: { waiter.done })
    webView.navigationDelegate = nil
    return (webView, WKContentWorld.world(name: "Bench"), window)
}

// MARK: Mermaid (same approach and render script as the app's MermaidRenderer)

final class MermaidBench: NSObject, WKScriptMessageHandler {
    let webView: WKWebView
    let window: NSWindow
    let world = WKContentWorld.world(name: "BenchMermaid")
    var ready = false
    init(source: String) {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        controller.addUserScript(WKUserScript(source: "window.webkit.messageHandlers.ready.postMessage(typeof mermaid);",
                                              injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        configuration.userContentController = controller
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1600, height: 1200), configuration: configuration)
        window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1600, height: 1200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = webView
        super.init()
        controller.add(self, contentWorld: world, name: "ready")
        webView.loadHTMLString("<!doctype html><html><body style=\"width:1600px\"><div id=\"mdr-stage\"></div></body></html>", baseURL: nil)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) { ready = true }
    func render(_ diagram: String) -> Bool {
        let script = """
        for (const theme of ["default", "dark"]) {
          mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme, htmlLabels: false, flowchart: { htmlLabels: false } });
          const id = "b" + Math.random().toString(36).slice(2);
          await mermaid.render(id, source, document.getElementById("mdr-stage"));
        }
        return true;
        """
        return (evaluate(webView, script, ["source": diagram], world: world) as? Bool) == true
    }
}

func webContentFootprintMB() -> Double {
    // Total memory of WebKit's web content processes (they are separate from this one).
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/ps")
    task.arguments = ["-axo", "rss=,command="]
    let pipe = Pipe()
    task.standardOutput = pipe
    try? task.run()
    // Read before waiting: ps's output is larger than the pipe buffer, so waiting
    // first deadlocks (ps blocks writing, we block waiting for it to exit).
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    let text = String(decoding: output, as: UTF8.self)
    return text.split(separator: "\n").filter { $0.contains("com.apple.WebKit.WebContent") }
        .compactMap { Double($0.trimmingCharacters(in: .whitespaces).split(separator: " ").first ?? "") }
        .reduce(0, +) / 1024
}

// MARK: Run

// Parser-only mode (BENCH_PARSER_ONLY=1): cmark-gfm on the raw files, the same loop as
// Tools/parser-bench (parse + render to HTML, median of 5), for comparing parsers.
if ProcessInfo.processInfo.environment["BENCH_PARSER_ONLY"] == "1" {
    for size in [10_000, 1_000_000, 10_000_000] {
        let url = workDir.appendingPathComponent("bench-\(size)-1.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
        func median(_ body: () -> Void) -> (Double, Double) {
            var times: [Double] = []
            for _ in 0..<5 { let t = now(); body(); times.append(ms(t)) }
            times.sort()
            return (times[2], times[0])
        }
        var htmlBytes = 0
        let cmark = median { htmlBytes = MarkdownRenderer.renderUnsanitized(text).html.utf8.count }
        let pre = median { _ = MarkdownPreprocessor.process(text) }
        print(String(format: "cmark-gfm %d bytes -> %d bytes html: median %.2f ms (min %.2f) | preprocessor median %.2f ms",
                     text.utf8.count, htmlBytes, cmark.0, cmark.1, pre.0))
    }
    exit(0)
}

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

var results: [[String: Any]] = []
let mermaidSource = (try? String(contentsOf: mermaidPath, encoding: .utf8)) ?? ""

// Script engine load (what the app's launch prewarm does), and its memory.
let memBefore = footprintMB()
var t = begin("engine-load")
_ = ScriptEngine.shared.supportsLanguage("swift") // loads highlight.js + KaTeX into JavaScriptCore
let engineLoadMS = ms(t)
let memAfterEngine = footprintMB()
print(String(format: "ENGINE load hljs+katex %.1f ms, +%.1f MB", engineLoadMS, memAfterEngine - memBefore))
results.append(["stage": "engine-load", "ms": engineLoadMS, "mb": memAfterEngine - memBefore])

// Mermaid load (only when a document has a diagram) and its memory (web content process).
let webBefore = webContentFootprintMB()
t = begin("mermaid-load")
let mermaid = MermaidBench(source: mermaidSource)
spin(until: { mermaid.ready })
let mermaidLoadMS = ms(t)
spin(until: { false }, timeout: 0.5)
let mermaidMB = webContentFootprintMB() - webBefore
print(String(format: "MERMAID load %.1f ms, +%.1f MB (web content process)", mermaidLoadMS, mermaidMB))
results.append(["stage": "mermaid-load", "ms": mermaidLoadMS, "mb": mermaidMB])

t = begin("preview-webview-start")
let (preview, world, previewWindow) = makePreview()
let previewLoadMS = ms(t)
print(String(format: "PREVIEW web view start %.1f ms", previewLoadMS))
_ = previewWindow
results.append(["stage": "preview-webview-start", "ms": previewLoadMS])

let codeFence = try! NSRegularExpression(pattern: "```(swift|javascript|python|rust|json)\\n([\\s\\S]*?)```")
let mermaidFence = try! NSRegularExpression(pattern: "```mermaid\\n([\\s\\S]*?)```")

for (label, size) in [("10 KB", 10_000), ("1 MB", 1_000_000), ("10 MB", 10_000_000)] {
    if !onlySizes.isEmpty && !onlySizes.contains(size) { continue }
    for (pass, variant) in [("cold", 1), ("warm", 2)] {
        _ = begin("\(label) \(pass) generate")
        let markdown = document(bytes: size, variant: variant + (size / 1000))
        let ns = markdown as NSString
        var row: [String: Any] = ["size": label, "pass": pass, "bytes": markdown.utf8.count]
        try? markdown.write(to: workDir.appendingPathComponent("bench-\(size)-\(variant).md"), atomically: true, encoding: .utf8)

        t = begin("\(label) \(pass) parse")
        let pre = MarkdownPreprocessor.process(markdown)
        let (raw, taskLines) = MarkdownRenderer.renderUnsanitized(pre.source)
        row["parse"] = ms(t)

        // highlight.js and KaTeX on their own (results are cached, so the sanitizer below excludes them).
        t = begin("\(label) \(pass) highlight")
        var highlightedChars = 0
        for match in codeFence.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
            let code = ns.substring(with: match.range(at: 2)), language = ns.substring(with: match.range(at: 1))
            let html = ScriptEngine.shared.highlight(code, language: language)
            highlightedChars += (html?.utf16.count ?? 0) + language.utf16.count + 1 + code.utf16.count
        }
        row["highlight"] = ms(t)
        row["highlightCacheCost"] = highlightedChars
        t = begin("\(label) \(pass) katex")
        for span in pre.math { _ = ScriptEngine.shared.renderMath(span.tex, display: span.display) }
        row["katex"] = ms(t)

        t = begin("\(label) \(pass) sanitize")
        let output = HTMLSanitizer.sanitizeDocument(raw, taskLines: taskLines, preprocessed: pre)
        row["sanitize"] = ms(t)

        // Hand-off into the page (string transfer + innerHTML parse), then layout.
        t = begin("\(label) \(pass) insert")
        _ = evaluate(preview, "document.getElementById('mdr-content').innerHTML = html; return 1;", ["html": output.html], world: world)
        row["insert"] = ms(t)
        t = begin("\(label) \(pass) layout")
        _ = evaluate(preview, "return document.body.scrollHeight + document.getElementById('mdr-content').getBoundingClientRect().height;", world: world)
        row["layout"] = ms(t)

        t = begin("\(label) \(pass) mermaid")
        var rendered = 0
        for match in mermaidFence.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
            if mermaid.render(ns.substring(with: match.range(at: 1))) { rendered += 1 }
        }
        row["mermaid"] = ms(t)
        row["diagrams"] = rendered
        row["codeBlocks"] = codeFence.numberOfMatches(in: markdown, range: NSRange(location: 0, length: ns.length))
        row["math"] = pre.math.count
        results.append(row)
        print(String(format: "%@ %@: parse %.1f | sanitize %.1f | hljs %.1f (%d blocks) | katex %.1f (%d) | insert %.1f | layout %.1f | mermaid %.1f (%d) ms",
                     label, pass, row["parse"] as! Double, row["sanitize"] as! Double, row["highlight"] as! Double, row["codeBlocks"] as! Int,
                     row["katex"] as! Double, row["math"] as! Int, row["insert"] as! Double, row["layout"] as! Double,
                     row["mermaid"] as! Double, rendered))
        _ = begin("\(label) \(pass) next")
    }
}
let data = try! JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
try! data.write(to: workDir.appendingPathComponent("stages.json"))
print("wrote \(workDir.appendingPathComponent("stages.json").path)")
exit(0)
