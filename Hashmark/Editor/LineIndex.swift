import Foundation

/// Where the editor text's line breaks are, kept current as it's edited, so a line number
/// is a binary search instead of a count from the top of the document (which ran several
/// times on every caret move, and took long enough to notice in a 10 MB document).
///
/// Same rules as `TaskListEditor.lineNumber`: CR, LF and CRLF (one break) end a line.
struct LineIndex {
    /// Offsets of the characters that end a line (a CR, or an LF not preceded by CR), sorted.
    private(set) var breaks: [Int] = []
    /// Length of the text the index describes (to detect a stale index).
    private(set) var textLength = 0

    init() {}

    init(scanning text: NSString) {
        breaks = Self.breaks(in: text, from: 0, to: text.length)
        textLength = text.length
    }

    /// 1-based line number of the line containing `offset` (as `TaskListEditor.lineNumber`).
    func lineNumber(at offset: Int) -> Int {
        1 + countOfBreaks(before: min(max(offset, 0), textLength))
    }

    /// Keeps the index current after an edit (`edited` and `delta` as NSTextStorage reports them).
    mutating func update(afterEditing edited: NSRange, changeInLength delta: Int, in text: NSString) {
        // Whether an LF ends a line depends on the character before it, so the characters
        // on either side of the edit are re-checked too.
        let low = max(0, edited.location - 1)
        let oldHigh = edited.location + (edited.length - delta) + 1
        let newHigh = min(text.length, NSMaxRange(edited) + 1)
        let first = countOfBreaks(before: low)
        let last = countOfBreaks(before: oldHigh)
        let replacement = Self.breaks(in: text, from: low, to: newHigh)
        breaks.replaceSubrange(first..<last, with: replacement)
        if delta != 0 {
            for i in (first + replacement.count)..<breaks.count { breaks[i] += delta }
        }
        textLength = text.length
    }

    private func countOfBreaks(before offset: Int) -> Int {
        var low = 0, high = breaks.count
        while low < high {
            let mid = (low + high) / 2
            if breaks[mid] < offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private static func breaks(in text: NSString, from start: Int, to end: Int) -> [Int] {
        guard start < end else { return [] }
        var result: [Int] = []
        var previous: unichar = start > 0 ? text.character(at: start - 1) : 0
        var buffer = [unichar](repeating: 0, count: min(16_384, end - start))
        var position = start
        buffer.withUnsafeMutableBufferPointer { chunk in
            while position < end {
                let count = min(chunk.count, end - position)
                text.getCharacters(chunk.baseAddress!, range: NSRange(location: position, length: count))
                for i in 0..<count {
                    let ch = chunk[i]
                    if ch == 0x0D || (ch == 0x0A && previous != 0x0D) { result.append(position + i) }
                    previous = ch
                }
                position += count
            }
        }
        return result
    }
}
