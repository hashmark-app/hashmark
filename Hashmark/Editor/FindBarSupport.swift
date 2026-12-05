import Foundation

/// Whether the editor's and the preview's find bars search incrementally (matches highlighted as
/// you type, Find Next moving through them).
///
/// On macOS 27.0 AppKit's find bar with incremental searching doesn't select the match on Find
/// Next (Return in the field, or Edit ▸ Find ▸ Find Next): the selection stays put or jumps to the
/// end of the text. A bare NSTextView in a new window does the same on 27.0.1, and selects the
/// match with incremental searching off; 27.2 is fixed. 27.1 wasn't checked, so it gets the plain
/// find bar too. Elsewhere the find bar stays incremental.
enum FindBarSupport {
    static var searchesIncrementally: Bool {
        #if DEBUG
        if plainForTesting { return false }
        #endif
        return searchesIncrementally(on: ProcessInfo.processInfo.operatingSystemVersion)
    }

    #if DEBUG
    /// Tests: the plain find bar of macOS 27.0 and 27.1 on any version (read when a find bar is
    /// first set up).
    static var plainForTesting = false
    #endif

    static func searchesIncrementally(on version: OperatingSystemVersion) -> Bool {
        !(version.majorVersion == 27 && version.minorVersion < 2)
    }
}
