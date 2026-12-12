import Foundation

public enum FrontMatterValue: Equatable {
    case scalar(String)
    case list([String])
    case block(String)
}

public enum AlmanacKind: String, CaseIterable {
    case memory, skill, routine, plan, generic
}

public struct FrontMatterEntry: Equatable {
    public let key: String
    public let value: FrontMatterValue
    public let isMuted: Bool
}

public enum FrontMatterParser {

    public static func parse(_ yaml: String) -> [FrontMatterEntry]? {
        let lines = yaml.components(separatedBy: "\n")
        var entries: [(String, FrontMatterValue)] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if line.trimmingCharacters(in: .whitespaces).isEmpty || isCommentLine(line) {
                i += 1
                continue
            }
            guard let colonIndex = findTopLevelColon(line) else {
                i += 1
                continue
            }
            let key = String(line[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            if key.isEmpty { i += 1; continue }
            let afterColon = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)

            if afterColon.isEmpty {
                let (blockValue, nextIndex) = parseBlockValue(lines: lines, startingAfter: i)
                entries.append((key, blockValue))
                i = nextIndex
            } else if afterColon == "|" || afterColon == ">" {
                let fold = afterColon == ">"
                let (text, nextIndex) = parseLiteralBlock(lines: lines, startingAfter: i)
                let processed = fold ? foldText(text) : text
                entries.append((key, .block(processed)))
                i = nextIndex
            } else if afterColon.hasPrefix("[") {
                let listValue = parseFlowList(afterColon)
                entries.append((key, listValue))
                i += 1
            } else {
                let scalar = stripScalarValue(afterColon)
                entries.append((key, .scalar(scalar)))
                i += 1
            }
        }
        guard !entries.isEmpty else { return nil }
        return entries.map { FrontMatterEntry(key: $0.0, value: $0.1, isMuted: false) }
    }

    private static func isCommentLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("#")
    }

    private static func findTopLevelColon(_ line: String) -> String.Index? {
        guard let first = line.first, !first.isWhitespace, first != "-", first != "#" else { return nil }
        return line.firstIndex(of: ":")
    }

    static func stripScalarValue(_ raw: String) -> String {
        var value = raw
        if value.count >= 2 {
            let first = value.first!
            if (first == "\"" || first == "'"), value.last == first {
                value = String(value.dropFirst().dropLast())
            } else {
                if let hash = findTrailingComment(value) {
                    value = String(value[..<hash]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return value
    }

    private static func findTrailingComment(_ value: String) -> String.Index? {
        var i = value.startIndex
        while i < value.endIndex {
            let ch = value[i]
            if ch == " " {
                let next = value.index(after: i)
                if next < value.endIndex && value[next] == "#" {
                    let afterHash = value.index(after: next)
                    if afterHash >= value.endIndex || value[afterHash] == " " {
                        return i
                    }
                }
            }
            i = value.index(after: i)
        }
        return nil
    }

    private static func parseBlockValue(lines: [String], startingAfter lineIndex: Int) -> (FrontMatterValue, Int) {
        var i = lineIndex + 1
        guard i < lines.count else { return (.scalar(""), lineIndex + 1) }
        let firstIndented = lines[i]
        guard !firstIndented.trimmingCharacters(in: .whitespaces).isEmpty else {
            return (.scalar(""), lineIndex + 1)
        }
        let indent = firstIndented.prefix(while: { $0 == " " || $0 == "\t" }).count
        guard indent > 0 else { return (.scalar(""), lineIndex + 1) }

        let trimmedFirst = firstIndented.trimmingCharacters(in: .whitespaces)
        if trimmedFirst.hasPrefix("- ") || trimmedFirst == "-" {
            var items: [String] = []
            while i < lines.count {
                let l = lines[i]
                if l.trimmingCharacters(in: .whitespaces).isEmpty { i += 1; continue }
                let lineIndent = l.prefix(while: { $0 == " " || $0 == "\t" }).count
                guard lineIndent >= indent else { break }
                let trimmed = l.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("- ") {
                    items.append(stripScalarValue(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                } else if trimmed == "-" {
                    items.append("")
                } else {
                    break
                }
                i += 1
            }
            return (.list(items), i)
        }

        var blockLines: [String] = []
        while i < lines.count {
            let l = lines[i]
            if l.trimmingCharacters(in: .whitespaces).isEmpty {
                blockLines.append("")
                i += 1
                continue
            }
            let lineIndent = l.prefix(while: { $0 == " " || $0 == "\t" }).count
            guard lineIndent >= indent else { break }
            blockLines.append(String(l.dropFirst(indent)))
            i += 1
        }
        while blockLines.last?.isEmpty == true { blockLines.removeLast() }
        return (.block(blockLines.joined(separator: "\n")), i)
    }

    private static func parseLiteralBlock(lines: [String], startingAfter lineIndex: Int) -> (String, Int) {
        var i = lineIndex + 1
        guard i < lines.count else { return ("", lineIndex + 1) }
        let firstLine = lines[i]
        guard !firstLine.trimmingCharacters(in: .whitespaces).isEmpty else {
            return ("", lineIndex + 1)
        }
        let indent = firstLine.prefix(while: { $0 == " " || $0 == "\t" }).count
        guard indent > 0 else { return ("", lineIndex + 1) }
        var blockLines: [String] = []
        while i < lines.count {
            let l = lines[i]
            if l.trimmingCharacters(in: .whitespaces).isEmpty {
                blockLines.append("")
                i += 1
                continue
            }
            let lineIndent = l.prefix(while: { $0 == " " || $0 == "\t" }).count
            guard lineIndent >= indent else { break }
            blockLines.append(String(l.dropFirst(indent)))
            i += 1
        }
        while blockLines.last?.isEmpty == true { blockLines.removeLast() }
        return (blockLines.joined(separator: "\n"), i)
    }

    private static func foldText(_ text: String) -> String {
        var result = ""
        var prevBlank = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                result += "\n"
                prevBlank = true
            } else {
                if !result.isEmpty && !prevBlank {
                    result += " "
                }
                result += line
                prevBlank = false
            }
        }
        return result
    }

    static func parseFlowList(_ text: String) -> FrontMatterValue {
        var s = text.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("[") else { return .scalar(text) }
        s = String(s.dropFirst())
        if let closeBracket = s.lastIndex(of: "]") {
            s = String(s[..<closeBracket])
        }
        if s.trimmingCharacters(in: .whitespaces).isEmpty { return .list([]) }
        var items: [String] = []
        var current = ""
        var inQuote: Character?
        for ch in s {
            if let q = inQuote {
                if ch == q { inQuote = nil } else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                inQuote = ch
            } else if ch == "," {
                items.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        let last = current.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { items.append(last) }
        return .list(items)
    }
}

// MARK: - Kind detection

public enum AlmanacKindDetector {

    private static let memoryKeys: Set<String> = ["kind", "confidence", "last_source", "supersedes"]
    private static let skillKeys: Set<String> = ["tools", "approvals", "policy"]
    private static let routineKeys: Set<String> = ["schedule"]

    public static func detect(entries: [FrontMatterEntry], fileURL: URL? = nil) -> AlmanacKind {
        let keys = Set(entries.map(\.key))
        let values = Dictionary(entries.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })

        if let schema = values["schema"], case .scalar(let s) = schema {
            let lower = s.lowercased()
            if lower.contains("memory") { return .memory }
            if lower.contains("skill") { return .skill }
            if lower.contains("routine") { return .routine }
            if lower.contains("plan") { return .plan }
        }

        let isMemoryByKeys = !memoryKeys.intersection(keys).isEmpty
        let isSkillByKeys = !skillKeys.intersection(keys).isEmpty
        let isRoutineByKeys = !routineKeys.intersection(keys).isEmpty

        if let id = values["id"], case .scalar(let s) = id {
            if s.hasPrefix("mem_") { return .memory }
            if s.hasPrefix("plan_") { return .plan }
        }

        if isRoutineByKeys { return .routine }
        if isMemoryByKeys && !isSkillByKeys { return .memory }
        if isSkillByKeys && !isMemoryByKeys {
            if keys.contains("name") || keys.contains("description") { return .skill }
        }

        if let hint = fileURL {
            let pathComponents = hint.pathComponents.map { $0.lowercased() }
            let filename = hint.lastPathComponent
            if filename == "SKILL.md" { return .skill }
            if pathComponents.contains("memory") || pathComponents.contains("memories") { return .memory }
            if pathComponents.contains("skills") { return .skill }
            if pathComponents.contains("routines") { return .routine }
            if pathComponents.contains("plans") { return .plan }
        }

        if isMemoryByKeys { return .memory }
        if isSkillByKeys { return .skill }

        if let status = values["status"], case .scalar = status,
           keys.contains("owner") || keys.contains("conv") {
            return .plan
        }

        return .generic
    }
}

// MARK: - Ordering

public enum FrontMatterOrdering {

    private static let memoryOrder = ["title", "kind", "tags", "agent", "source", "last_source",
                                       "created", "updated", "confidence", "links", "supersedes"]
    private static let skillOrder = ["name", "description", "version", "tools", "approvals", "policy"]
    private static let routineOrder = ["name", "schedule", "enabled", "skill", "agent", "approval"]

    private static let alwaysLast: Set<String> = ["id", "schema"]

    public static func ordered(_ entries: [FrontMatterEntry], kind: AlmanacKind) -> [FrontMatterEntry] {
        let canonicalOrder: [String]
        switch kind {
        case .memory:  canonicalOrder = memoryOrder
        case .skill:   canonicalOrder = skillOrder
        case .routine: canonicalOrder = routineOrder
        case .plan, .generic: canonicalOrder = []
        }

        let entryMap = Dictionary(entries.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        let fileOrder = entries.map(\.key)
        var result: [FrontMatterEntry] = []
        var used: Set<String> = []

        for key in canonicalOrder {
            if let entry = entryMap[key] {
                result.append(FrontMatterEntry(key: entry.key, value: entry.value, isMuted: false))
                used.insert(key)
            }
        }

        for key in fileOrder where !used.contains(key) && !alwaysLast.contains(key) {
            if let entry = entryMap[key] {
                result.append(FrontMatterEntry(key: entry.key, value: entry.value, isMuted: false))
                used.insert(key)
            }
        }

        for key in ["id", "schema"] {
            if let entry = entryMap[key], !used.contains(key) {
                result.append(FrontMatterEntry(key: entry.key, value: entry.value, isMuted: true))
                used.insert(key)
            }
        }

        return result
    }
}

// MARK: - Date formatting

public enum FrontMatterDateFormatter {
    private static let iso8601Full: NSRegularExpression = {
        try! NSRegularExpression(pattern:
            #"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2})?(\.\d+)?(Z|[+-]\d{2}:\d{2}))?$"#)
    }()

    static func isISO8601(_ value: String) -> Bool {
        iso8601Full.firstMatch(in: value, range: NSRange(location: 0, length: (value as NSString).length)) != nil
    }

    /// The moment an ISO 8601 value names. A date with no time is that calendar day in
    /// `timeZone` (midnight local), not midnight UTC, so it never lands on the day before.
    public static func date(from value: String, timeZone: TimeZone = .current) -> Date? {
        guard isISO8601(value) else { return nil }
        let hasTime = value.contains("T")
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        if hasTime {
            formatter.formatOptions.insert(.withFullTime)
            if value.contains(".") {
                formatter.formatOptions.insert(.withFractionalSeconds)
            }
        } else {
            formatter.timeZone = timeZone
        }
        return formatter.date(from: value)
    }

    static func formatDate(_ value: String, locale: Locale = .current, timeZone: TimeZone = .current) -> (formatted: String, original: String)? {
        guard let date = date(from: value, timeZone: timeZone) else { return nil }
        let display = DateFormatter()
        display.locale = locale
        display.timeZone = timeZone
        display.dateStyle = .medium
        display.timeStyle = value.contains("T") ? .short : .none
        return (display.string(from: date), value)
    }
}

// MARK: - Layout

/// What the front matter table shows: an optional document heading (the title), the rows that
/// are always visible, and the rows kept behind a collapsed "More" disclosure.
public struct FrontMatterLayout: Equatable {
    /// The title (or name) promoted to the document's H1; its row is not in the table.
    public var heading: String?
    public var primary: [FrontMatterEntry]
    public var more: [FrontMatterEntry]

    /// Files that are not Almanac's (no `schema` key) show every row when there are this many or
    /// fewer; with more, this many stay visible and the rest go under "More".
    public static let compactRowLimit = 6

    /// The rows an Almanac file shows without opening "More" (canonical order is kept).
    public static func primaryKeys(for kind: AlmanacKind) -> [String]? {
        switch kind {
        case .memory:  return ["kind", "tags", "agent", "updated", "confidence"]
        case .skill:   return ["description", "version", "tools"]
        case .routine: return ["schedule", "enabled", "skill", "agent"]
        case .plan:    return ["status", "owner", "updated"]
        case .generic: return nil
        }
    }

    /// - Parameters:
    ///   - ordered: the entries in display order (`FrontMatterOrdering.ordered`).
    ///   - bodyHasLeadingH1: the document body starts with an H1, so the title is not repeated.
    public static func make(ordered: [FrontMatterEntry], kind: AlmanacKind,
                            bodyHasLeadingH1: Bool) -> FrontMatterLayout {
        var rows = ordered
        var heading: String?
        if !bodyHasLeadingH1 {
            for key in ["title", "name"] {
                if let index = rows.firstIndex(where: { $0.key == key }),
                   case .scalar(let text) = rows[index].value,
                   !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    heading = text
                    rows.remove(at: index)
                    break
                }
            }
        }
        let isAlmanac = ordered.contains { $0.key == "schema" }
        if isAlmanac, let keys = primaryKeys(for: kind) {
            let primary = rows.filter { keys.contains($0.key) }
            if !primary.isEmpty {
                return FrontMatterLayout(heading: heading, primary: primary,
                                         more: rows.filter { !keys.contains($0.key) })
            }
        }
        let limit = compactRowLimit
        if rows.count <= limit { return FrontMatterLayout(heading: heading, primary: rows, more: []) }
        return FrontMatterLayout(heading: heading, primary: Array(rows.prefix(limit)),
                                 more: Array(rows.dropFirst(limit)))
    }
}

// MARK: - HTML rendering

public enum FrontMatterHTML {

    /// Every row in one table (no heading, nothing collapsed).
    public static func render(entries: [FrontMatterEntry], kind: AlmanacKind,
                              locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        table(entries, kind: kind, dataLine: true, locale: locale, timeZone: timeZone)
    }

    /// The title as an H1, the primary rows as a table, and the rest in a collapsed
    /// `<details>` "More" with a second table that lines up with the first.
    public static func render(layout: FrontMatterLayout, kind: AlmanacKind,
                              locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        var html = ""
        if let heading = layout.heading {
            html += "<h1 class=\"mdr-fm-title\">" + HTMLSanitizer.escapeText(heading) + "</h1>"
        }
        if !layout.primary.isEmpty {
            html += table(layout.primary, kind: kind, dataLine: true, locale: locale, timeZone: timeZone)
        }
        if !layout.more.isEmpty {
            html += "<details class=\"mdr-fm-more\"><summary>More</summary>"
            html += table(layout.more, kind: kind, dataLine: layout.primary.isEmpty, locale: locale, timeZone: timeZone)
            html += "</details>"
        }
        return html
    }

    private static func table(_ entries: [FrontMatterEntry], kind: AlmanacKind, dataLine: Bool,
                              locale: Locale, timeZone: TimeZone) -> String {
        let line = dataLine ? " data-line=\"1\"" : ""
        var html = "<table class=\"mdr-front-matter mdr-fm\"\(line) data-kind=\"\(kind.rawValue)\"><tbody>"
        for entry in entries {
            let rowClass = entry.isMuted ? " class=\"mdr-fm-muted\"" : ""
            html += "<tr\(rowClass)><th scope=\"row\">"
            html += HTMLSanitizer.escapeText(entry.key)
            html += "</th><td>"
            html += renderValue(entry.value, key: entry.key, locale: locale, timeZone: timeZone)
            html += "</td></tr>"
        }
        html += "</tbody></table>"
        return html
    }

    private static func renderValue(_ value: FrontMatterValue, key: String,
                                     locale: Locale, timeZone: TimeZone) -> String {
        switch value {
        case .scalar(let s):
            if s.isEmpty { return "" }
            if let dateResult = FrontMatterDateFormatter.formatDate(s, locale: locale, timeZone: timeZone) {
                return "<time datetime=\"\(HTMLSanitizer.escapeAttribute(dateResult.original))\" title=\"\(HTMLSanitizer.escapeAttribute(dateResult.original))\">\(HTMLSanitizer.escapeText(dateResult.formatted))</time>"
            }
            return HTMLSanitizer.escapeText(s)
        case .list(let items):
            if items.isEmpty { return "<span class=\"mdr-fm-muted\">\u{2013}</span>" }
            return items.map { "<span class=\"mdr-fm-chip\">\(HTMLSanitizer.escapeText($0))</span>" }.joined()
        case .block(let text):
            return "<pre class=\"mdr-fm-block\">\(HTMLSanitizer.escapeText(text))</pre>"
        }
    }
}
