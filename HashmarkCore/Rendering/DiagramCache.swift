import Foundation

/// Rendered Mermaid diagrams, shared between the (background) renderer and the
/// main-thread `MermaidRenderer` that fills it.
///
/// Diagrams are rendered to SVG once and displayed as `<img src="data:image/svg+xml…">`.
/// An SVG used as an image is fully inert: it cannot run script, load anything,
/// or style the page around it.
public final class DiagramCache {
    public static let shared = DiagramCache()

    public enum Entry: Equatable {
        case rendered(light: String, dark: String) // SVG markup
        case failed(String)
    }

    public struct Key: Hashable {
        public let source: String
    }

    /// When false (e.g. in Quick Look), diagrams are shown as source code instead.
    public var isRenderingAvailable = false

    private let lock = NSLock()
    private var entries: [Key: Entry] = [:]
    private var order: [Key] = []
    private let limit = 200

    public func entry(for source: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return entries[Key(source: source)]
    }

    public func store(_ entry: Entry, for source: String) {
        lock.lock(); defer { lock.unlock() }
        let key = Key(source: source)
        if entries[key] == nil { order.append(key) }
        entries[key] = entry
        while order.count > limit {
            entries[order.removeFirst()] = nil
        }
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        entries = [:]
        order = []
    }
}
