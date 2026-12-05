import AVFoundation
import HashmarkCore
import UIKit
import WebKit
import XCTest
@testable import HashmarkReader

/// The iOS reader: the Mac app's rendering pipeline, in a page with no script and no network.
final class ReaderTests: XCTestCase {
    private func spin(until condition: () -> Bool, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return condition()
    }

    // MARK: Rendering

    func testRendersWithTheSharedPipeline() {
        let rendered = ReaderPage.render(ReaderSample.markdown + "\n<script>alert(1)</script>\n<img src=x onerror=alert(1)>\n")
        XCTAssertTrue(rendered.html.contains("<table"), "GFM tables (cmark-gfm)")
        XCTAssertTrue(rendered.html.contains("class=\"katex"), "KaTeX math")
        XCTAssertTrue(rendered.html.contains("hljs-"), "highlighted code")
        XCTAssertFalse(rendered.html.contains("<script"), "sanitized (SwiftSoup allowlist)")
        XCTAssertFalse(rendered.html.contains("onerror"), "sanitized")
        XCTAssertFalse(rendered.html.contains("mdr-math-pending"), "all math rendered: the page has no script to finish it")
        XCTAssertTrue(rendered.html.contains("task-list-item-checkbox"))
        XCTAssertFalse(ReaderPage.body(of: rendered).contains("<input type=\"checkbox\" class"), "task checkboxes read-only")
        XCTAssertTrue(ReaderPage.body(of: rendered).contains("<input type=\"checkbox\" disabled class=\"task-list-item-checkbox\""))
        XCTAssertEqual(rendered.headings.map(\.title), ["Tidepool", "Install", "Usage", "Tides", "Maths", "Flow", "Links", "Changelog", "Stations", "License"])
    }

    func testDecodesTheEncodingsTheMacAppReads() throws {
        let samples: [Data] = [
            Data([0xEF, 0xBB, 0xBF]) + Data("# Café".utf8),
            Data([0xFF, 0xFE]) + "# Café".data(using: .utf16LittleEndian)!,
            Data([0x23, 0x20, 0x43, 0x61, 0x66, 0xE9]), // Latin-1
        ]
        for (index, data) in samples.enumerated() {
            let document = MarkdownFileDocument(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("x.md"))
            try document.load(fromContents: data, ofType: nil)
            XCTAssertEqual(document.text, "# Café", "sample \(index)")
        }
        // One BOM marks the encoding; a second U+FEFF is content (as on the Mac).
        XCTAssertEqual(try TextDecoding.decode(Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]) + Data("x".utf8)), "\u{FEFF}x")
        let document = MarkdownFileDocument(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("y.md"))
        XCTAssertThrowsError(try document.contents(forType: "net.daringfireball.markdown"), "a reader never writes")
    }

    // MARK: No network

    func testNoNetworkUnlessRemoteImagesAreOn() {
        let off = PreviewTemplate.contentSecurityPolicy(allowRemoteImages: false)
        for directive in ["default-src 'none'", "connect-src 'none'", "script-src 'none'", "frame-src 'none'", "form-action 'none'"] {
            XCTAssertTrue(off.contains(directive), directive)
        }
        XCTAssertFalse(off.contains("https:") || off.contains("http:"), off)
        let on = PreviewTemplate.contentSecurityPolicy(allowRemoteImages: true)
        XCTAssertTrue(on.contains("img-src md-preview: data: https: http:"), on)
        XCTAssertTrue(on.contains("connect-src 'none'"), "images only, nothing else")

        UserDefaults.standard.removeObject(forKey: ReaderSettings.remoteImagesKey)
        XCTAssertFalse(ReaderSettings.loadsRemoteImages, "off by default")
    }

    func testOnlyThePageLoadsAndTappedLinksOpenOutside() {
        let page = URL(string: "md-preview://local/docs/.mdr-preview-1.html")!
        XCTAssertEqual(ReaderPage.action(for: page, pageURL: page, isTap: false), .load)
        XCTAssertEqual(ReaderPage.action(for: URL(string: page.absoluteString + "#install")!, pageURL: page, isTap: true), .load)
        let web = URL(string: "https://example.com/tidepool")!
        XCTAssertEqual(ReaderPage.action(for: web, pageURL: page, isTap: true), .openOutside(web))
        XCTAssertEqual(ReaderPage.action(for: web, pageURL: page, isTap: false), .ignore, "never loaded without a tap")
        XCTAssertEqual(ReaderPage.action(for: URL(string: "javascript:alert(1)")!, pageURL: page, isTap: true), .ignore)
        XCTAssertEqual(ReaderPage.action(for: URL(string: "file:///etc/hosts")!, pageURL: page, isTap: true), .ignore)
    }

    // MARK: The app

    func testInfoPlist() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.toddw.Hashmark", "one universal purchase with the Mac app")
        XCTAssertEqual(info["ITSAppUsesNonExemptEncryption"] as? Bool, false)
        XCTAssertEqual(info["UISupportsDocumentBrowser"] as? Bool, true)
        XCTAssertEqual(info["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)
        let types = try XCTUnwrap(info["CFBundleDocumentTypes"] as? [[String: Any]])
        XCTAssertTrue(types.contains { ($0["LSItemContentTypes"] as? [String])?.contains("net.daringfireball.markdown") == true })
        XCTAssertEqual(UIDevice.current.userInterfaceIdiom == .pad || UIDevice.current.userInterfaceIdiom == .phone, true)
    }

    func testOutlineLabelsForVoiceOver() {
        let heading = OutlineHeading(level: 2, title: "Install", line: 5, anchor: "install")
        XCTAssertEqual(OutlineViewController.accessibilityLabel(for: heading), "Install, heading level 2")
    }

    /// The whole document in the real reader: math in KaTeX's fonts, Mermaid drawn as an inert
    /// image, the outline, and a jump to a heading.
    func testReaderShowsTheDocument() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Reader-\(UUID().uuidString).md")
        // Longer than any screen, so the jump to the last heading has to scroll.
        let filler = (1...60).map { "Paragraph \($0) of filler text, long enough to wrap onto a second line on a phone." }
        try Data((ReaderSample.markdown + "\n\n" + filler.joined(separator: "\n\n") + "\n\n## End\n").utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        let previousRoot = window.rootViewController
        let reader = ReaderViewController(document: MarkdownFileDocument(fileURL: url))
        window.rootViewController = UINavigationController(rootViewController: reader)
        addTeardownBlock { window.rootViewController = previousRoot }

        func page(_ script: String) -> Any? {
            var result: Any?, done = false
            reader.webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient) { result = try? $0.get(); done = true }
            _ = spin(until: { done }, timeout: 10)
            return result
        }
        XCTAssertTrue(spin(until: { reader.pagesLoaded > 0 }, timeout: 20), "page loaded")
        XCTAssertEqual(reader.rendered?.headings.count, 11)
        XCTAssertTrue(spin(until: {
            (page("return document.querySelectorAll('img[src^=\"data:image/svg+xml\"]').length") as? Int ?? 0) > 0
        }, timeout: 30), "Mermaid diagram drawn")
        XCTAssertGreaterThan(page("return document.querySelectorAll('.katex').length") as? Int ?? 0, 0)
        XCTAssertTrue(spin(until: {
            page("await document.fonts.ready; return [...document.fonts].some(f => f.family.includes('KaTeX') && f.status === 'loaded')") as? Bool == true
        }, timeout: 10), "KaTeX's fonts loaded from the app")
        XCTAssertEqual(page("return document.body.classList.contains('mdr-remote-off')") as? Bool, true, "remote images off")
        let speech = page("return [...document.querySelectorAll('.mdr-math-speech')].map(e => e.textContent)") as? [String] ?? []
        XCTAssertEqual(speech.first, "h sub max minus h sub min", "VoiceOver reads math")
        XCTAssertEqual(speech.count, page("return document.querySelectorAll('.katex').length") as? Int)
        XCTAssertEqual(page("return [...document.querySelectorAll('.katex')].every(e => e.getAttribute('aria-hidden') === 'true')") as? Bool, true)

        let before = page("return window.scrollY") as? Double ?? 0
        reader.scroll(to: try XCTUnwrap(reader.rendered?.headings.last))
        XCTAssertTrue(spin(until: { (page("return window.scrollY") as? Double ?? 0) > before + 100 }, timeout: 5), "outline jump")
    }

    // MARK: Reloads

    private func showReader(_ markdown: String) throws -> ReaderViewController {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Reader-\(UUID().uuidString).md")
        try Data(markdown.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        let previousRoot = window.rootViewController
        let reader = ReaderViewController(document: MarkdownFileDocument(fileURL: url))
        window.rootViewController = UINavigationController(rootViewController: reader)
        addTeardownBlock { window.rootViewController = previousRoot }
        XCTAssertTrue(spin(until: { reader.pagesLoaded > 0 }, timeout: 20), "page loaded")
        return reader
    }

    private func page(_ reader: ReaderViewController, _ script: String) -> Any? {
        var result: Any?, done = false
        reader.webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .defaultClient) { result = try? $0.get(); done = true }
        _ = spin(until: { done }, timeout: 10)
        return result
    }

    /// Turning Load Remote Images on or off reloads the page (its Content-Security-Policy
    /// changes); it opens where the reader was, not back at the top.
    func testLoadRemoteImagesKeepsTheReadingPosition() throws {
        let previous = ReaderSettings.loadsRemoteImages
        ReaderSettings.loadsRemoteImages = false
        addTeardownBlock { ReaderSettings.loadsRemoteImages = previous }
        let filler = (1...200).map { "Paragraph \($0) of filler text, long enough to wrap onto a second line on a phone." }
        let reader = try showReader("# Long\n\n" + filler.joined(separator: "\n\n") + "\n")
        func scrollY() -> Double { page(reader, "return window.scrollY") as? Double ?? -1 }

        _ = page(reader, "window.scrollTo(0, 3000); return window.scrollY")
        XCTAssertTrue(spin(until: { abs(scrollY() - 3000) < 1 }, timeout: 5), "scrolled down: \(scrollY())")
        for on in [true, false] {
            let loaded = reader.pagesLoaded
            reader.setLoadsRemoteImages(on)
            XCTAssertTrue(spin(until: { reader.pagesLoaded > loaded }, timeout: 20), "reloaded")
            XCTAssertEqual(page(reader, "return document.body.classList.contains('mdr-remote-off')") as? Bool, !on,
                           "the new page has remote images \(on ? "on" : "off")")
            XCTAssertTrue(spin(until: { abs(scrollY() - 3000) < 2 }, timeout: 5),
                          "still where the reader was with remote images \(on ? "on" : "off"): \(scrollY())")
        }
    }

    // MARK: Files beside the note

    /// A short H.264 video (10 frames, 64 × 64).
    private func writeVideo(to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            XCTAssertTrue(spin(until: { input.isReadyForMoreMediaData }, timeout: 5))
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 25), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        var finished = false
        writer.finishWriting { finished = true }
        XCTAssertTrue(spin(until: { finished }, timeout: 10))
        XCTAssertEqual(writer.status, .completed, String(describing: writer.error))
    }

    /// A video beside the note (Files grants the note alone): the page says the folder is needed,
    /// its link opens the folder picker at that folder, and once the folder is granted the page
    /// reloads without the note and the video loads.
    func testVideoBesideTheNoteNeedsItsFolderThenPlays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Surf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try writeVideo(to: folder.appendingPathComponent("surf-clip.mp4"))
        let note = folder.appendingPathComponent("Video-in-Markdown.md")
        try Data("# Video\n\n![Surf clip](surf-clip.mp4)\n".utf8).write(to: note)
        XCTAssertTrue(FolderAccess.referencesLocalFiles("![Surf clip](surf-clip.mp4)"))
        XCTAssertFalse(FolderAccess.referencesLocalFiles("![Surf](https://example.com/surf.mp4) [top](#video)"))

        var granted = false
        FolderAccess.readableForTesting = { _ in granted }
        addTeardownBlock { FolderAccess.readableForTesting = nil }
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        let previousRoot = window.rootViewController
        let reader = ReaderViewController(document: MarkdownFileDocument(fileURL: note))
        window.rootViewController = UINavigationController(rootViewController: reader)
        addTeardownBlock { window.rootViewController = previousRoot }
        XCTAssertTrue(spin(until: { reader.pagesLoaded > 0 }, timeout: 20), "page loaded")

        XCTAssertTrue(reader.needsFolderAccess)
        let link = page(reader, "const a = document.querySelector('.mdr-folder-note a'); return a ? a.getAttribute('href') : null") as? String
        XCTAssertEqual(link, ReaderPage.allowFolderURL.absoluteString, "the note asks for the folder")
        XCTAssertEqual((page(reader, "return document.querySelector('.mdr-folder-note').textContent") as? String)?
            .contains(folder.lastPathComponent), true, "it names the folder")
        let pageURL = try XCTUnwrap(reader.webView.url)
        XCTAssertEqual(ReaderPage.action(for: ReaderPage.allowFolderURL, pageURL: pageURL, isTap: true), .allowFolderAccess)
        XCTAssertEqual(ReaderPage.action(for: ReaderPage.allowFolderURL, pageURL: pageURL, isTap: false), .ignore)

        reader.askForFolderAccess()
        let picker = try XCTUnwrap(reader.presentedViewController as? UIDocumentPickerViewController, "the folder picker")
        XCTAssertEqual(picker.directoryURL?.standardizedFileURL, folder.standardizedFileURL, "opened at the note's folder")
        var dismissed = false
        reader.dismiss(animated: false) { dismissed = true }
        XCTAssertTrue(spin(until: { dismissed }, timeout: 5))

        granted = true
        let loaded = reader.pagesLoaded
        reader.documentPicker(picker, didPickDocumentsAt: [folder])
        XCTAssertTrue(spin(until: { reader.pagesLoaded > loaded }, timeout: 20), "reloaded")
        XCTAssertFalse(reader.needsFolderAccess)
        XCTAssertEqual(page(reader, "return document.querySelectorAll('.mdr-folder-note').length") as? Int, 0, "no note")
        XCTAssertTrue(spin(until: {
            (self.page(reader, "const v = document.querySelector('video'); return v && !v.error ? v.readyState : -1") as? Int ?? -1) >= 1
        }, timeout: 15), "the video beside the note loads: \(page(reader, "const v = document.querySelector('video'); return v ? [v.readyState, v.error && v.error.code, v.currentSrc].join(' ') : 'none'") ?? "nil")")
    }
}
