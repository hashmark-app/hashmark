import Darwin
import Foundation

/// Tells a slow runner from a slow web view: a thread of the test process wakes every second and
/// notes how late it was, and each time it asks the main queue and notes how late that answered.
/// Late ticks from the process itself mean the runner starved it; on-time ticks while a page
/// waits mean the wait is the web view's. Lateness over a second is printed (HOST-TICK) with the
/// uptime, to read against the NAV-TRACE lines; a summary is printed when the bundle ends.
final class HostTicker: @unchecked Sendable {
    static let shared = HostTicker()
    private let lock = NSLock()
    private var started = false
    private var ticks = 0
    private var worstBackground = 0.0
    private var worstMain = 0.0
    private var oldestUnanswered: Double?
    private var outstanding = 0
    private var mainPort: mach_port_t = 0
    private var stackLow: UInt = 0
    private var stackHigh: UInt = 0
    private var lastStack = 0.0
    private var stacksThisStall = 0

    func startOnce() {
        lock.lock(); defer { lock.unlock() }
        guard !started else { return }
        started = true
        // The main thread's identity, to read its stack when it stalls (MAIN-STALL-STACK).
        let captureMain = { [self] in
            let me = pthread_self()
            lock.lock()
            mainPort = pthread_mach_thread_np(me)
            stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(me))
            stackLow = stackHigh - UInt(pthread_get_stacksize_np(me))
            lock.unlock()
        }
        if Thread.isMainThread { captureMain() } else { DispatchQueue.main.async(execute: captureMain) }
        let thread = Thread { [self] in
            var last = ProcessInfo.processInfo.systemUptime
            while true {
                Thread.sleep(forTimeInterval: 1)
                let now = ProcessInfo.processInfo.systemUptime
                let late = now - last - 1
                last = now
                note(background: late)
                if late > 0.5 { print(String(format: "HOST-TICK background thread woke %.2f s late at uptime %.2f", late, now)) }
                stackIfStalled(at: now)
                lock.lock(); outstanding += 1; if oldestUnanswered == nil { oldestUnanswered = now }; lock.unlock()
                DispatchQueue.main.async { [self] in
                    let answered = ProcessInfo.processInfo.systemUptime - now
                    lock.lock(); outstanding -= 1; if outstanding == 0 { oldestUnanswered = nil; stacksThisStall = 0 }; lock.unlock()
                    note(main: answered)
                    if answered > 1 { print(String(format: "HOST-TICK main queue answered %.2f s late (asked at uptime %.2f)", answered, now)) }
                }
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// While the main queue has not answered for 2 s, the main thread's stack is printed (every 3 s, at
    /// most 6 times per stall): what it is doing while it does not answer. The thread is suspended only
    /// to copy its frame addresses (no allocation meanwhile), and symbolicated after it runs again.
    private func stackIfStalled(at now: Double) {
        lock.lock()
        guard let asked = oldestUnanswered, now - asked > 2, now - lastStack > 3, stacksThisStall < 6, mainPort != 0 else { lock.unlock(); return }
        lastStack = now
        stacksThisStall += 1
        let port = mainPort, low = stackLow, high = stackHigh
        lock.unlock()
        #if arch(arm64)
        let capacity = 64
        let frames = UnsafeMutablePointer<UInt>.allocate(capacity: capacity)
        defer { frames.deallocate() }
        var count = 0
        if thread_suspend(port) == KERN_SUCCESS {
            var state = arm_thread_state64_t()
            var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
            let result = withUnsafeMutablePointer(to: &state) { pointer in
                pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                    thread_get_state(port, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &size)
                }
            }
            if result == KERN_SUCCESS {
                frames[count] = UInt(state.__pc); count += 1
                frames[count] = UInt(state.__lr); count += 1
                var fp = UInt(state.__fp)
                while count < capacity, fp >= low, fp + 16 <= high, fp % 8 == 0 {
                    let frame = UnsafePointer<UInt>(bitPattern: fp)!
                    let next = frame[0], returnAddress = frame[1]
                    if returnAddress == 0 { break }
                    frames[count] = returnAddress; count += 1
                    if next <= fp { break }
                    fp = next
                }
            }
            thread_resume(port)
        }
        var lines = [String(format: "MAIN-STALL-STACK main queue unanswered for %.1f s at uptime %.2f", now - asked, now)]
        for index in 0..<count {
            var info = Dl_info()
            let address = frames[index]
            if dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0 {
                let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "?" } ?? "?"
                let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
                lines.append("MAIN-STALL-STACK   #\(index) \(image) \(symbol) +\(address - UInt(bitPattern: info.dli_saddr))")
            } else {
                lines.append("MAIN-STALL-STACK   #\(index) 0x\(String(address, radix: 16))")
            }
        }
        print(lines.joined(separator: "\n"))
        #endif
    }

    private func note(background late: Double) {
        lock.lock(); defer { lock.unlock() }
        ticks += 1
        worstBackground = max(worstBackground, late)
    }

    private func note(main late: Double) {
        lock.lock(); defer { lock.unlock() }
        worstMain = max(worstMain, late)
    }

    var summary: String {
        lock.lock(); defer { lock.unlock() }
        return String(format: "HOST-TICK-SUMMARY %d ticks, worst background lateness %.2f s, worst main-queue delay %.2f s", ticks, worstBackground, worstMain)
    }
}
