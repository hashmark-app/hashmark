import Foundation

/// Moves a heading's whole section (the heading and everything up to the next
/// heading of the same or a higher level) to another place in the document.
public enum SectionMover {

    /// UTF-16 offset of the start of each line (index 0 = line 1). LF, CR and CRLF end lines, like cmark.
    public static func lineStarts(_ text: NSString) -> [Int] {
        var starts = [0]
        let n = text.length
        var i = 0
        while i < n {
            let c = text.character(at: i)
            if c == 0x0A {
                starts.append(i + 1)
            } else if c == 0x0D {
                if i + 1 < n, text.character(at: i + 1) == 0x0A { i += 1 }
                starts.append(i + 1)
            }
            i += 1
        }
        return starts
    }

    private static func offset(ofLine line: Int, starts: [Int], length: Int) -> Int {
        guard line >= 1 else { return 0 }
        return line - 1 < starts.count ? min(starts[line - 1], length) : length
    }

    /// Character range of `heading`'s section.
    public static func sectionRange(of heading: OutlineHeading, headings: [OutlineHeading], in text: NSString) -> NSRange {
        let starts = lineStarts(text)
        let start = offset(ofLine: heading.line, starts: starts, length: text.length)
        let next = headings.first { $0.line > heading.line && $0.level <= heading.level }
        let end = next.map { offset(ofLine: $0.line, starts: starts, length: text.length) } ?? text.length
        return NSRange(location: start, length: max(0, end - start))
    }

    /// The edit that moves `heading`'s section so it starts where `target` starts
    /// (or to the end of the document when `target` is nil). Nil if it wouldn't move.
    public static func moveSection(_ heading: OutlineHeading, before target: OutlineHeading?, headings: [OutlineHeading],
                            in text: String) -> (range: NSRange, replacement: String)? {
        let ns = text as NSString
        let source = sectionRange(of: heading, headings: headings, in: ns)
        guard source.length > 0 else { return nil }
        let destination = target.map { offset(ofLine: $0.line, starts: lineStarts(ns), length: ns.length) } ?? ns.length
        // Dropping inside (or right at either edge of) the section itself changes nothing.
        guard destination < source.location || destination > NSMaxRange(source) else { return nil }

        var section = ns.substring(with: source)
        if !section.hasSuffix("\n") && !section.hasSuffix("\r") { section += "\n" }
        if destination < source.location {
            let middle = ns.substring(with: NSRange(location: destination, length: source.location - destination))
            var replacement = section + middle
            if NSMaxRange(source) == ns.length, !text.hasSuffix("\n"), replacement.hasSuffix("\n") {
                replacement.removeLast() // keep the file's original "no trailing newline"
            }
            return (NSRange(location: destination, length: NSMaxRange(source) - destination), replacement)
        } else {
            var middle = ns.substring(with: NSRange(location: NSMaxRange(source), length: destination - NSMaxRange(source)))
            if !middle.isEmpty, !middle.hasSuffix("\n"), !middle.hasSuffix("\r") { middle += "\n" }
            return (NSRange(location: source.location, length: destination - source.location), middle + section)
        }
    }
}
