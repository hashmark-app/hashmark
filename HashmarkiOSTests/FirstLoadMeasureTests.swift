import UIKit
import XCTest
@testable import HashmarkReader

/// Measures the reader's first page (load request to commit and to finish), for the comparison of the
/// app's WebContent warm-up on and off. Skipped unless HASHMARK_FIRST_LOAD_MEASURE is set (a CI step does).
final class FirstLoadMeasureTests: XCTestCase {
    func testFirstLoadTiming() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["HASHMARK_FIRST_LOAD_MEASURE"] == nil, "measurement only")
        let warmUpOff = ProcessInfo.processInfo.environment["HASHMARK_NO_WEB_WARMUP"] != nil
        // A user opens a document some seconds after launch: let the warm-up finish first.
        if !warmUpOff {
            let started = ProcessInfo.processInfo.systemUptime
            while !ReaderWebWarmUp.hasLoaded && ProcessInfo.processInfo.systemUptime - started < 90 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Measure-\(UUID().uuidString).md")
        try Data("# Measure\n\nA note with **bold** text.\n".utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first)
        let previousRoot = window.rootViewController
        let reader = ReaderViewController(document: MarkdownFileDocument(fileURL: url))
        window.rootViewController = UINavigationController(rootViewController: reader)
        addTeardownBlock { window.rootViewController = previousRoot }
        let started = ProcessInfo.processInfo.systemUptime
        while reader.pagesLoaded == 0 && ProcessInfo.processInfo.systemUptime - started < 90 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let t = try XCTUnwrap(reader.firstLoadTimings, "the page loaded")
        print(String(format: "FIRST-LOAD-MEASURE warm-up \(warmUpOff ? "off" : "on"): commit %.2f s, finish %.2f s; ", t.commit, t.finish) + ReaderWebWarmUp.status)
    }
}
