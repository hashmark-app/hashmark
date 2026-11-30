import Foundation

/// Finds and flips GFM task list markers (`[ ]` ⇄ `[x]`) in markdown source.
public enum TaskListEditor {
    /// Optional blockquote prefixes, indentation, a list marker, whitespace, then `[ ]`/`[x]`.
    private static let regex = try! NSRegularExpression(
        pattern: #"^((?:[ \t]*>)*[ \t]*(?:[-+*]|\d{1,9}[.)])[ \t]+)\[([ xX])\]"#
    )

    public struct Edit: Equatable {
        /// UTF-16 range in the source to replace (the single character inside the brackets).
        public let range: NSRange
        public let replacement: String
    }

    /// The UTF-16 range of the given 1-based line (without its terminator).
    /// Lines are split exactly like cmark does: on LF, CR, or CRLF only.
    public static func rangeOfLine(_ line: Int, in text: NSString) -> NSRange? {
        guard line >= 1 else { return nil }
        let length = text.length
        var current = 1
        var start = 0
        var index = 0
        while index < length {
            let ch = text.character(at: index)
            if ch == 0x0A || ch == 0x0D {
                if current == line { return NSRange(location: start, length: index - start) }
                if ch == 0x0D, index + 1 < length, text.character(at: index + 1) == 0x0A { index += 1 }
                current += 1
                start = index + 1
            }
            index += 1
        }
        return current == line ? NSRange(location: start, length: length - start) : nil
    }

    /// 1-based line number (cmark semantics) containing the UTF-16 offset.
    public static func lineNumber(atUTF16Offset offset: Int, in text: NSString) -> Int {
        // Reads the text in chunks (one call per 16K characters, not one per character):
        // this runs on every caret move, and in a 10 MB document that matters.
        var line = 1
        let end = min(max(offset, 0), text.length)
        var previous: unichar = 0
        var position = 0
        var buffer = [unichar](repeating: 0, count: 16_384)
        buffer.withUnsafeMutableBufferPointer { chunk in
            while position < end {
                let count = min(chunk.count, end - position)
                text.getCharacters(chunk.baseAddress!, range: NSRange(location: position, length: count))
                for i in 0..<count {
                    let ch = chunk[i]
                    if ch == 0x0D || (ch == 0x0A && previous != 0x0D) { line += 1 }
                    previous = ch
                }
                position += count
            }
        }
        return line
    }

    /// Computes the edit that sets the task on `line` to `checked`.
    /// Returns nil if the line is not a task item.
    public static func edit(toSetTaskOnLine line: Int, checked: Bool, in text: String) -> Edit? {
        let ns = text as NSString
        guard let lineRange = rangeOfLine(line, in: ns) else { return nil }
        let lineText = ns.substring(with: lineRange)
        guard let match = regex.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) else {
            return nil
        }
        let markRange = match.range(at: 2)
        return Edit(
            range: NSRange(location: lineRange.location + markRange.location, length: markRange.length),
            replacement: checked ? "x" : " "
        )
    }

    /// Whether the task on `line` is currently checked (nil if not a task).
    public static func isChecked(line: Int, in text: String) -> Bool? {
        guard let edit = edit(toSetTaskOnLine: line, checked: true, in: text) else { return nil }
        let current = (text as NSString).substring(with: edit.range)
        return current.lowercased() == "x"
    }

    public static func apply(_ edit: Edit, to text: String) -> String {
        (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }
}
