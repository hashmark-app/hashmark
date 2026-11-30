import Foundation

/// Aligned GFM tables from rows of cells (rich paste, CSV and spreadsheet import).
public enum MarkdownTable {
    /// Markdown table from rows (the first row is the header).
    public static func markdown(_ rows: [[String]]) -> String {
        guard let header = rows.first, !header.isEmpty else { return "" }
        let columns = rows.map(\.count).max() ?? header.count
        func cell(_ text: String) -> String {
            text.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        let padded = rows.map { row in (0..<columns).map { $0 < row.count ? cell(row[$0]) : "" } }
        let widths = (0..<columns).map { column in max(3, padded.map { $0[column].count }.max() ?? 3) }
        func line(_ cells: [String]) -> String {
            "| " + cells.enumerated().map { $0.element.padding(toLength: widths[$0.offset], withPad: " ", startingAt: 0) }
                .joined(separator: " | ") + " |"
        }
        var lines = [line(padded[0]), "| " + widths.map { String(repeating: "-", count: $0) }.joined(separator: " | ") + " |"]
        lines += padded.dropFirst().map(line)
        return lines.joined(separator: "\n") + "\n"
    }
}
