import Foundation

/// Edits GFM pipe tables in markdown source, keeping every column aligned.
///
/// Rows are numbered like the preview: 0 is the header, 1… are body rows
/// (the `| --- |` delimiter line is skipped).
public enum TableEditor {
    public enum Alignment: Equatable { case none, left, center, right }

    public struct Table: Equatable {
        /// UTF-16 range of the table's lines (including the final line break, if any).
        public var range: NSRange
        public var rows: [[String]]
        public var alignments: [Alignment]
        public var lineEnding: String
    }

    public static let maxCellLength = 10_000

    /// The table whose first line is `line` (1-based).
    public static func table(atLine line: Int, in text: String) -> Table? {
        let ns = text as NSString
        let starts = SectionMover.lineStarts(ns)
        guard line >= 1, line - 1 < starts.count else { return nil }
        var lines: [(text: String, range: NSRange)] = []
        var index = line - 1
        while index < starts.count {
            let start = starts[index]
            guard start < ns.length else { break }
            let lineRange = ns.lineRange(for: NSRange(location: start, length: 0))
            var content = ns.substring(with: lineRange)
            while content.hasSuffix("\n") || content.hasSuffix("\r") { content.removeLast() }
            if content.trimmingCharacters(in: .whitespaces).isEmpty || !content.contains("|") { break }
            lines.append((content, lineRange))
            index += 1
        }
        guard lines.count >= 2 else { return nil }
        let first = lines[0].text.trimmingCharacters(in: .whitespaces)
        guard !first.hasPrefix(">") else { return nil } // tables inside quotes aren't edited
        let delimiter = cells(of: lines[1].text)
        guard !delimiter.isEmpty, delimiter.allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil }) else { return nil }
        let alignments: [Alignment] = delimiter.map { cell in
            switch (cell.hasPrefix(":"), cell.hasSuffix(":")) {
            case (true, true): return .center
            case (true, false): return .left
            case (false, true): return .right
            default: return .none
            }
        }
        let rows = [cells(of: lines[0].text)] + lines.dropFirst(2).map { cells(of: $0.text) }
        let last = lines[lines.count - 1].range
        let range = NSRange(location: lines[0].range.location, length: NSMaxRange(last) - lines[0].range.location)
        let ending = ns.substring(with: lines[0].range).hasSuffix("\r\n") ? "\r\n" : "\n"
        return Table(range: range, rows: rows, alignments: alignments, lineEnding: ending)
    }

    /// Splits a table row into trimmed cells, honouring `\|` escapes and pipes inside code spans.
    public static func cells(of line: String) -> [String] {
        var text = Substring(line.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("|") { text = text.dropFirst() }
        var cells: [String] = []
        var current = ""
        var inCode = 0
        var iterator = text.makeIterator()
        var pending = iterator.next()
        while let c = pending {
            pending = iterator.next()
            if c == "\\", let next = pending, next == "|" {
                current += "\\|"
                pending = iterator.next()
            } else if c == "`" {
                var run = 1
                while pending == "`" { run += 1; pending = iterator.next() }
                inCode = inCode == 0 ? run : (inCode == run ? 0 : inCode)
                current += String(repeating: "`", count: run)
            } else if c == "|" && inCode == 0 {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(c)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty || !line.trimmingCharacters(in: .whitespaces).hasSuffix("|") { cells.append(tail) }
        return cells
    }

    /// Re-serializes a table with every column padded to the same width.
    public static func format(_ table: Table) -> String {
        let columns = max(table.rows.map(\.count).max() ?? 0, table.alignments.count)
        let rows = table.rows.map { row in (0..<columns).map { $0 < row.count ? row[$0] : "" } }
        let alignments = (0..<columns).map { $0 < table.alignments.count ? table.alignments[$0] : .none }
        let widths = (0..<columns).map { column in max(3, rows.map { $0[column].count }.max() ?? 3) }
        func pad(_ text: String, _ width: Int, _ alignment: Alignment) -> String {
            let space = width - text.count
            guard space > 0 else { return text }
            switch alignment {
            case .right: return String(repeating: " ", count: space) + text
            case .center: return String(repeating: " ", count: space / 2) + text + String(repeating: " ", count: space - space / 2)
            default: return text + String(repeating: " ", count: space)
            }
        }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { pad($0.element, widths[$0.offset], alignments[$0.offset]) }.joined(separator: " | ") + " |"
        }
        let delimiter = "| " + alignments.enumerated().map { index, alignment -> String in
            let w = widths[index]
            switch alignment {
            case .none: return String(repeating: "-", count: w)
            case .left: return ":" + String(repeating: "-", count: w - 1)
            case .right: return String(repeating: "-", count: w - 1) + ":"
            case .center: return ":" + String(repeating: "-", count: w - 2) + ":"
            }
        }.joined(separator: " | ") + " |"
        let lines = [line(rows[0]), delimiter] + rows.dropFirst().map(line)
        return lines.joined(separator: table.lineEnding)
    }

    /// Markdown source of one cell, or nil if there is no such cell.
    public static func cellSource(line: Int, row: Int, column: Int, in text: String) -> String? {
        guard let table = table(atLine: line, in: text), table.rows.indices.contains(row), column >= 0,
              column < max(table.rows[0].count, table.alignments.count) else { return nil }
        let cells = table.rows[row]
        return column < cells.count ? cells[column].replacingOccurrences(of: "\\|", with: "|") : ""
    }

    /// The edit that sets one cell (and re-aligns the table).
    public static func setCell(line: Int, row: Int, column: Int, to value: String, in text: String) -> (range: NSRange, replacement: String)? {
        guard var table = table(atLine: line, in: text), table.rows.indices.contains(row), column >= 0,
              column < max(table.rows[0].count, table.alignments.count), value.count <= maxCellLength else { return nil }
        let cell = value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ").trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\|", with: "|").replacingOccurrences(of: "|", with: "\\|")
        while table.rows[row].count <= column { table.rows[row].append("") }
        table.rows[row][column] = cell
        return replacement(for: table, in: text)
    }

    /// The edit that appends an empty row.
    public static func addRow(line: Int, in text: String) -> (range: NSRange, replacement: String)? {
        guard var table = table(atLine: line, in: text) else { return nil }
        table.rows.append(Array(repeating: "", count: max(table.rows[0].count, table.alignments.count)))
        return replacement(for: table, in: text)
    }

    private static func replacement(for table: Table, in text: String) -> (range: NSRange, replacement: String) {
        let ns = text as NSString
        let original = ns.substring(with: table.range)
        var formatted = format(table)
        if original.hasSuffix("\r\n") { formatted += "\r\n" } else if original.hasSuffix("\n") || original.hasSuffix("\r") { formatted += table.lineEnding }
        return (table.range, formatted)
    }
}
