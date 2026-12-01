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
    private var watchedInode: UInt64?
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
    }

    private static func inode(of path: String) -> UInt64? {
        var info = stat()
        return stat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    private func openFile() {
        fileSource?.cancel()
        fileSource = nil
        watchedInode = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return } // missing right now (deleted, mid-rename): the folder watcher reopens it
        watchedInode = Self.inode(of: url.path)
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke, .link], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            if !flags.isDisjoint(with: [.delete, .rename, .revoke]) {
                // The file we were watching is gone or was replaced.
                self.fileSource?.cancel()
                self.fileSource = nil
            }
            self.schedule()
        }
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
            let current = Self.inode(of: self.url.path)
            if self.fileSource == nil || current != self.watchedInode { self.openFile() }
            if current != nil { self.handler() } else { self.onMissing() }
        }
        pending = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.coalescing, execute: item)
    }
}
