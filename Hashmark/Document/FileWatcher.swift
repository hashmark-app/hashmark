import Foundation
import HashmarkCore

/// Watches one file for changes made by other programs, within milliseconds.
///
/// Two kernel event sources cover every way editors and tools write files:
/// - the file itself (`write`/`extend`/`attrib`): in-place writes and appends;
/// - its folder (`write`): atomic saves that rename a new file over the old one
///   (vim, VS Code, most tools), and delete-then-recreate.
/// When the file is replaced, its watcher is re-opened on the new file.
/// Bursts of events (an agent appending line by line) are coalesced.
final class FileWatcher {
    let url: URL
    private let onMissing: () -> Void
    private let handler: () -> Void
    private var fileSource: DispatchSourceFileSystemObject?
    private var directorySource: DispatchSourceFileSystemObject?
    private var watchedFD: Int32?
    private var pending: DispatchWorkItem?

    /// Delay used to coalesce bursts of events into one reload.
    static let coalescing: TimeInterval = 0.008

    init(url: URL, onMissing: @escaping () -> Void, handler: @escaping () -> Void) {
        self.url = url.standardizedFileURL
        self.handler = handler
        self.onMissing = onMissing
        openDirectory()
        openFile()
    }

    deinit { stop() }

    func stop() {
        pending?.cancel()
        fileSource?.cancel()
        directorySource?.cancel()
        fileSource = nil
        directorySource = nil
        watchedFD = nil
    }

    /// F_GETPATH follows the open vnode across renames. Verify that the returned path
    /// still names this descriptor's file; a replacement can reuse the name at any time.
    private func watches(_ path: String) -> Bool {
        guard let fd = watchedFD else { return false }
        var opened = stat(), current = stat()
        return fstat(fd, &opened) == 0 && opened.st_nlink > 0 && stat(path, &current) == 0
            && opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }

    var movedURL: URL? {
        guard let fd = watchedFD else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) == 0 else { return nil }
        let path = String(cString: buffer)
        guard watches(path) else { return nil }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private func openFile() {
        fileSource?.cancel()
        fileSource = nil
        watchedFD = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return } // missing right now (deleted, mid-rename): the folder watcher reopens it
        watchedFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke, .link], queue: .main)
        source.setEventHandler { [weak self] in self?.schedule() }
        source.setCancelHandler { close(fd) }
        source.resume()
        fileSource = source
    }

    private func openDirectory() {
        let fd = open(url.deletingLastPathComponent().path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write], queue: .main)
        source.setEventHandler { [weak self] in self?.schedule() }
        source.setCancelHandler { close(fd) }
        source.resume()
        directorySource = source
    }

    private func schedule() {
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Re-attach to the file if it was replaced (atomic save) or recreated.
            guard FileManager.default.fileExists(atPath: self.url.path) else {
                // Keep the descriptor through the grace period, even if the item moves again.
                return self.onMissing()
            }
            if !self.watches(self.url.path) { self.openFile() }
            self.handler()
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coalescing, execute: item)
    }
}
