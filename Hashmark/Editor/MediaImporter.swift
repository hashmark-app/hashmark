import AppKit

/// Turns pasted or dropped things into markdown: images and videos are stored
/// next to the document (in `images/` and `videos/`), CSV and spreadsheet
/// ranges become tables, and markdown files become relative links.
enum MediaImporter {
    enum Kind: Equatable { case image, video, csv, markdown, other }

    /// Files listed in the sidebar and Quick Open, and linked when dropped.
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn", "mdwn", "mdtext", "mdx"]

    static func kind(of url: URL) -> Kind {
        let ext = url.pathExtension.lowercased()
        if PreviewSchemeHandler.imageExtensions.contains(ext) { return .image }
        if HTMLSanitizer.videoExtensions.contains(ext) { return .video }
        if ext == "csv" || ext == "tsv" { return .csv }
        if markdownExtensions.contains(ext) { return .markdown }
        return .other
    }

    // MARK: Files

    /// Path of `file` relative to `directory`, or nil if it isn't inside it.
    static func relativePath(of file: URL, in directory: URL) -> String? {
        let filePath = file.standardizedFileURL.path
        let dirPath = directory.standardizedFileURL.path
        guard filePath.hasPrefix(dirPath + "/") else { return nil }
        return String(filePath.dropFirst(dirPath.count + 1))
    }

    /// Relative path from `directory` to `file`, using `../` when needed.
    static func linkPath(to file: URL, from directory: URL) -> String {
        if let inside = relativePath(of: file, in: directory) { return inside }
        let fileParts = file.standardizedFileURL.pathComponents
        let dirParts = directory.standardizedFileURL.pathComponents
        var common = 0
        while common < min(fileParts.count, dirParts.count), fileParts[common] == dirParts[common] { common += 1 }
        let ups = Array(repeating: "..", count: dirParts.count - common)
        return (ups + fileParts[common...]).joined(separator: "/")
    }

    /// Makes `file` available next to the document and returns its relative path.
    /// Files already inside the document's folder are referenced where they are.
    static func place(_ file: URL, documentDirectory: URL) throws -> String {
        if let relative = relativePath(of: file, in: documentDirectory) { return relative }
        let folder = kind(of: file) == .video ? "videos" : "images"
        let destinationFolder = documentDirectory.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let destination = uniqueURL(destinationFolder.appendingPathComponent(file.lastPathComponent))
        try FileManager.default.copyItem(at: file, to: destination)
        return folder + "/" + destination.lastPathComponent
    }

    /// Saves pasted image data as `images/image-<date>.<ext>`.
    static func save(_ data: Data, fileExtension: String, documentDirectory: URL, date: Date = Date()) throws -> String {
        let folder = documentDirectory.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = uniqueURL(folder.appendingPathComponent("image-\(formatter.string(from: date)).\(fileExtension)"))
        try data.write(to: url, options: .withoutOverwriting)
        return "images/" + url.lastPathComponent
    }

    static func uniqueURL(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        for n in 2... {
            let candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)")
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    /// Percent-encodes a relative path for a markdown link destination.
    static func encodedPath(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "()<> ")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    static func imageMarkdown(path: String, alt: String) -> String {
        "![\(escapeLabel(alt))](\(encodedPath(path)))"
    }

    static func linkMarkdown(path: String, title: String) -> String {
        "[\(escapeLabel(title))](\(encodedPath(path)))"
    }

    private static func escapeLabel(_ text: String) -> String {
        text.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }

    // MARK: Tables

    /// Markdown table from rows (the first row is the header).
    static func tableMarkdown(_ rows: [[String]]) -> String {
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

    /// RFC 4180-style CSV (quoted fields, doubled quotes, newlines inside quotes).
    static func parseCSV(_ text: String, separator: Character = ",", maxRows: Int = 1_000) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = Array(text).makeIterator()
        var pending: Character? = iterator.next()
        while let c = pending {
            pending = iterator.next()
            if inQuotes {
                if c == "\"" {
                    if pending == "\"" { field.append("\""); pending = iterator.next() } else { inQuotes = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                inQuotes = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r\n" || c == "\r" {
                row.append(field); field = ""
                rows.append(row); row = []
                if rows.count >= maxRows { return rows }
            } else {
                field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// Tab-separated text copied from a spreadsheet: at least 2 rows and 2 columns,
    /// every row with the same number of cells. Otherwise nil (paste as text).
    static func spreadsheetRows(_ text: String) -> [[String]]? {
        let trimmed = text.trimmingCharacters(in: .newlines)
        guard trimmed.contains("\t"), trimmed.contains("\n") || trimmed.contains("\r") else { return nil }
        let rows = parseCSV(trimmed, separator: "\t")
        guard rows.count >= 2, let columns = rows.first?.count, columns >= 2,
              rows.allSatisfy({ $0.count == columns }) else { return nil }
        return rows
    }

    // MARK: Pasteboard

    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")
    static let jpegType = NSPasteboard.PasteboardType("public.jpeg")

    /// Raw image data on the pasteboard (a screenshot, "Copy Image"), as a file extension + bytes.
    /// Only used when there is no text on the pasteboard.
    static func imageData(from pasteboard: NSPasteboard) -> (data: Data, fileExtension: String)? {
        let types = pasteboard.types ?? []
        guard !types.contains(.string) else { return nil }
        if types.contains(gifType), let data = pasteboard.data(forType: gifType) { return (data, "gif") }
        if types.contains(.png), let data = pasteboard.data(forType: .png) { return (data, "png") }
        if types.contains(jpegType), let data = pasteboard.data(forType: jpegType) { return (data, "jpg") }
        if types.contains(.tiff), let data = pasteboard.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) {
            return (png, "png")
        }
        return nil
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    /// A single http(s)/mailto URL, suitable for turning a selection into a link.
    static func linkURL(from string: String?) -> String? {
        guard let text = string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              !text.contains(where: { $0.isWhitespace }), let scheme = HTMLSanitizer.scheme(of: text),
              ["http", "https", "mailto"].contains(scheme), URL(string: text) != nil else { return nil }
        return text
    }
}
