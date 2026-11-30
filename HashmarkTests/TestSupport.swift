import AppKit
import AVFoundation
import Network
import XCTest
@testable import Hashmark
@testable import HashmarkCore

extension XCTestCase {
    /// Spins the run loop until `condition` is true or the timeout passes.
    @discardableResult
    func spin(until condition: () -> Bool, timeout: TimeInterval = 10) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            pumpEvents()
        }
        return condition()
    }

    func spin(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { pumpEvents() }
    }

    /// Runs one pass of the real AppKit event loop. AppKit closes undo groups
    /// (and so updates the document's edited state) at the end of each event,
    /// exactly as it does for user input.
    private func pumpEvents() {
        let marker = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                        timestamp: 0, windowNumber: 0, context: nil,
                                        subtype: 0, data1: 0, data2: 0)!
        NSApp.postEvent(marker, atStart: false)
        if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
    }

    func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mdr-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

/// Hosts a PreviewController in a real (off-screen) window.
final class PreviewHarness {
    let preview: PreviewController
    let window: NSWindow

    init(allowRemoteImages: Bool = false, directory: URL? = nil) {
        preview = PreviewController(allowRemoteImages: allowRemoteImages)
        window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: 800, height: 900),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = preview.webView
        window.orderFront(nil)
        preview.linkActionHandler = { _ in }
        preview.documentDirectory = directory
    }

    deinit { window.orderOut(nil) }

    func load(_ html: String, raw: Bool = false, in test: XCTestCase) {
        var done = false
        if raw {
            preview._unsafeSetRawHTMLForTesting(html) { done = true }
        } else {
            preview.setHTML(html)
            preview.whenContentIsCurrent { done = true }
        }
        XCTAssertTrue(test.spin(until: { done }, timeout: 15), "preview never became ready")
    }

    func eval(_ script: String, in test: XCTestCase) -> Any? {
        var result: Result<Any, Error>?
        preview.evaluateInBridgeWorld(script) { result = $0 }
        test.spin(until: { result != nil })
        switch result {
        case .success(let value): return value
        case .failure(let error): XCTFail("JS error: \(error)"); return nil
        case nil: XCTFail("JS timed out"); return nil
        }
    }
}

