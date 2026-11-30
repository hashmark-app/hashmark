import AppKit
import HashmarkCore

/// Opt-in timing of the document-open path (`HASHMARK_TRACE_OPEN=1`), used to keep
/// opening under the 200 ms budget.
enum OpenTrace {
    /// Main-thread responsiveness probe (with HASHMARK_TRACE_OPEN=1): from the moment the window
    /// is shown, logs every time the main thread was busy for longer than 100 ms at a stretch.
    private static var stallTimer: Timer?
    private static var lastTick = CFAbsoluteTimeGetCurrent()
    private static var longestStall = 0.0

    private static var activity: NSObjectProtocol?

    private static func startStallProbe() {
        guard stallTimer == nil else { return }
        // Without this, App Nap throttles the probe's timer when the window isn't frontmost,
        // and an idle app looks like it's stalling for ~200 ms at a time.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "stall probe")
        lastTick = CFAbsoluteTimeGetCurrent()
        let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
            let now = CFAbsoluteTimeGetCurrent()
            let gap = (now - lastTick) * 1000
            lastTick = now
            if gap > 100 { print(String(format: "STALL %.0f ms at %.1f ms", gap, (now - start) * 1000)); fflush(stdout) }
            if gap > longestStall { longestStall = gap }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallTimer = timer
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Prints the longest main-thread stall since the window was shown.
    static func reportLongestStall() {
        guard enabled else { return }
        print(String(format: "LONGEST-STALL %.0f ms", longestStall))
        fflush(stdout)
    }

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
        if label == "window shown" { startStallProbe() }
        if label == "preview content shown" || label == "full preview shown" {
            // This process's memory (as Activity Monitor shows it); the web content process is separate.
            let moment = label == "full preview shown" ? "full" : "first"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                print(String(format: "MEMORY %.1f MB 1s-after-%@-preview", footprintMB(), moment))
                fflush(stdout)
            }
        }
        let env = ProcessInfo.processInfo.environment
        // Warm opens follow the first preview content, or with HASHMARK_TRACE_SECOND_AFTER_FULL=1
        // the whole document (so a large document's full render isn't cut short by the next open).
        let trigger = env["HASHMARK_TRACE_SECOND_AFTER_FULL"] == "1" ? "full preview shown" : "preview content shown"
        guard label == trigger else { return }
        let warmOpens = Int(env["HASHMARK_TRACE_SECOND_COUNT"] ?? "") ?? 3
        if openedSecond < warmOpens, let second = env["HASHMARK_TRACE_SECOND"] {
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
