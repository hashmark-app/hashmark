import Foundation
import os

/// UI tests only (started when a HASHMARK_UITEST_ variable is set): notices when the main thread
/// hasn't answered for 2 seconds, and logs how long and where it was last seen, at public privacy,
/// so a hung test leaves a trace in the simulator's log.
///
/// Another thread can't read the main thread's stack, so the main thread records its own stack
/// whenever it answers. When it stops answering, the last stack it recorded is logged. That is
/// where it was just before it stopped, not inside the call that blocked it.
final class MainThreadWatchdog {
    static let shared = MainThreadWatchdog()
    private let log = Logger(subsystem: "com.toddw.Hashmark", category: "watchdog")
    private let queue = DispatchQueue(label: "com.toddw.Hashmark.watchdog", qos: .utility)
    private let lock = NSLock()
    private var lastAnswer = Date()
    private var lastStack: [String] = []
    private var waiting = false
    private var reported = false
    private var timer: DispatchSourceTimer?

    static var isUITest: Bool {
        ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("HASHMARK_UITEST_") }
    }

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 0.5)
        timer.setEventHandler { [weak self] in self?.check() }
        timer.resume()
        self.timer = timer
        log.notice("main-thread watchdog started")
    }

    private func check() {
        lock.lock()
        let pending = waiting
        let silent = Date().timeIntervalSince(lastAnswer)
        let stack = lastStack
        let alreadyReported = reported
        if !pending { waiting = true }
        lock.unlock()

        if pending, silent >= 2, !alreadyReported {
            lock.lock(); reported = true; lock.unlock()
            let lines = stack.prefix(30).joined(separator: " | ")
            log.error("WATCHDOG main thread hasn't answered for \(String(format: "%.1f", silent), privacy: .public) s; its last recorded stack: \(lines, privacy: .public)")
        }
        guard !pending else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let symbols = Thread.callStackSymbols
            self.lock.lock()
            let wasSilent = Date().timeIntervalSince(self.lastAnswer)
            let wasReported = self.reported
            self.lastAnswer = Date()
            self.lastStack = symbols
            self.waiting = false
            self.reported = false
            self.lock.unlock()
            if wasReported {
                self.log.notice("WATCHDOG main thread answered again after \(String(format: "%.1f", wasSilent), privacy: .public) s")
            }
        }
    }
}
