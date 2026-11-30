import AppKit
import HashmarkCore

/// Opt-in timing of the document-open path (`HASHMARK_TRACE_OPEN=1`), used to keep
/// opening under the 200 ms budget.
enum OpenTrace {
    static let enabled = ProcessInfo.processInfo.environment["HASHMARK_TRACE_OPEN"] == "1"
    private static var start = CFAbsoluteTimeGetCurrent()
    private static var openedSecond = 0

    static func begin(_ label: String) {
        guard enabled else { return }
        start = CFAbsoluteTimeGetCurrent()
        print("OPEN-TRACE begin \(label)")
    }

    /// A free-form trace line (with HASHMARK_TRACE_OPEN=1).
    static func log(_ line: String) {
        guard enabled else { return }
        print("TRACE " + line)
        fflush(stdout)
    }

    static func mark(_ label: String) {
        guard enabled else { return }
        print(String(format: "OPEN-TRACE %7.1f ms  %@", (CFAbsoluteTimeGetCurrent() - start) * 1000, label))
        fflush(stdout)
        guard label == "preview content shown" else { return }
        let env = ProcessInfo.processInfo.environment
        if openedSecond < 3, let second = env["HASHMARK_TRACE_SECOND"] {
            // Measure opening documents in the already-running app (warm path).
            openedSecond += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                begin("warm open #\(openedSecond)")
                let copy = URL(fileURLWithPath: second).deletingLastPathComponent()
                    .appendingPathComponent("warm-\(openedSecond)-" + URL(fileURLWithPath: second).lastPathComponent)
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.copyItem(at: URL(fileURLWithPath: second), to: copy)
                NSDocumentController.shared.openDocument(withContentsOf: copy, display: true) { _, _, _ in }
            }
        } else if env["HASHMARK_TRACE_EXIT"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { exit(0) }
        }
    }
}
