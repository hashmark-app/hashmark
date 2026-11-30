import Foundation
import HashmarkCore

/// A small thread-safe record of the last few texts written to disk.
final class WriteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []

    func record(_ text: String) {
        lock.lock(); defer { lock.unlock() }
        texts.append(text)
        if texts.count > 4 { texts.removeFirst() }
    }

    func contains(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return texts.contains(text)
    }
}
