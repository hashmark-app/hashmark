import Foundation

public enum DocxImporter {
    public static func convert(_ data: Data) -> Result<ImportResult, ImportFailure> {
        let zip: ZipReader
        do { zip = try ZipReader(data: data) } catch let e as ImportFailure { return .failure(e) } catch { return .failure(.corrupt) }

        guard let docEntry = zip.entry(named: "word/document.xml") else { return .failure(.corrupt) }
        let docXML: String
        do { docXML = try zip.readString(docEntry) } catch { return .failure(.corrupt) }

        let styles = (try? zip.entry(named: "word/styles.xml").flatMap { try zip.readString($0) }) ?? nil
        let numbering = (try? zip.entry(named: "word/numbering.xml").flatMap { try zip.readString($0) }) ?? nil
        let rels = (try? zip.entry(named: "word/_rels/document.xml.rels").flatMap { try zip.readString($0) }) ?? nil

        let parser = DocxParser(documentXML: docXML, stylesXML: styles, numberingXML: numbering, relsXML: rels)
        let result = parser.parse()
        guard !result.markdown.isEmpty else { return .failure(.empty) }
        return .success(result)
    }
}

final class DocxParser {
    private let documentXML: String
    private let headingStyles: Set<String>
    private let headingLevels: [String: Int]
    private let numberingFormats: [String: [Int: NumberingLevel]]
    private let relationships: [String: String]

    struct NumberingLevel {
        let format: String
        let level: Int
    }

    init(documentXML: String, stylesXML: String?, numberingXML: String?, relsXML: String?) {
        self.documentXML = documentXML
        var headingStyles = Set<String>()
        var headingLevels: [String: Int] = [:]

        if let xml = stylesXML {
            let stylesParser = DocxStylesParser(xml: xml)
            stylesParser.parse()
            headingStyles = stylesParser.headingStyleIds
            headingLevels = stylesParser.headingLevelMap
        }
        self.headingStyles = headingStyles
        self.headingLevels = headingLevels

        if let xml = numberingXML {
            let numParser = DocxNumberingParser(xml: xml)
            numParser.parse()
            self.numberingFormats = numParser.formats
        } else {
            self.numberingFormats = [:]
        }

        if let xml = relsXML {
            let relsParser = DocxRelsParser(xml: xml)
            relsParser.parse()
            self.relationships = relsParser.relationships
        } else {
            self.relationships = [:]
        }
    }

    func parse() -> ImportResult {
        let parser = DocxDocumentParser(
            xml: documentXML,
            headingStyles: headingStyles,
            headingLevels: headingLevels,
            numberingFormats: numberingFormats,
            relationships: relationships
        )
        parser.parse()
        let md = parser.markdown.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var notes: [ImportResult.Note] = []
        if parser.imageCount > 0 { notes.append(.skippedImages(parser.imageCount)) }
        return ImportResult(markdown: md, notes: notes)
    }
}

// MARK: - Styles parser

private final class DocxStylesParser: NSObject, XMLParserDelegate {
    private let xml: String
    var headingStyleIds = Set<String>()
    var headingLevelMap: [String: Int] = [:]

    private var currentStyleId: String?
    private var currentStyleName: String?
    private var inStyle = false

    init(xml: String) { self.xml = xml }

    func parse() {
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "style" {
            currentStyleId = attributes["w:styleId"]
            currentStyleName = nil
            inStyle = true
        } else if local == "name", inStyle {
            currentStyleName = attributes["w:val"]
        } else if local == "outlineLvl", inStyle, let id = currentStyleId {
            if let val = attributes["w:val"], let level = Int(val) {
                headingStyleIds.insert(id)
                headingLevelMap[id] = min(level + 1, 6)
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "style" {
            if let id = currentStyleId, let name = currentStyleName?.lowercased(),
               name.hasPrefix("heading") {
                headingStyleIds.insert(id)
                if headingLevelMap[id] == nil {
                    let num = Int(name.filter(\.isNumber))
                    headingLevelMap[id] = min(num ?? 1, 6)
                }
            }
            inStyle = false
            currentStyleId = nil
            currentStyleName = nil
        }
    }
}

// MARK: - Numbering parser

private final class DocxNumberingParser: NSObject, XMLParserDelegate {
    private let xml: String
    var formats: [String: [Int: DocxParser.NumberingLevel]] = [:]

    private var currentNumId: String?
    private var currentLevel: Int?
    private var currentFormat: String?
    /// `w:num` instances (what paragraphs reference) mapped to their `w:abstractNum`.
    private var instanceToAbstract: [String: String] = [:]
    private var currentInstance: String?

    init(xml: String) { self.xml = xml }

    func parse() {
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        parser.parse()
        // Paragraphs reference numId, not abstractNumId; real documents rarely use the same value for both.
        for (instance, abstract) in instanceToAbstract {
            if let levels = formats[abstract] { formats[instance] = levels }
        }
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "abstractNum" {
            currentNumId = attributes["w:abstractNumId"]
        } else if local == "lvl", let val = attributes["w:ilvl"] {
            currentLevel = Int(val)
            currentFormat = nil
        } else if local == "numFmt" {
            currentFormat = attributes["w:val"]
        } else if local == "num" {
            currentInstance = attributes["w:numId"]
        } else if local == "abstractNumId", let instance = currentInstance, let val = attributes["w:val"] {
            instanceToAbstract[instance] = val
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "lvl", let numId = currentNumId, let level = currentLevel {
            let fmt = currentFormat ?? "bullet"
            formats[numId, default: [:]][level] = DocxParser.NumberingLevel(format: fmt, level: level)
            currentLevel = nil
            currentFormat = nil
        } else if local == "abstractNum" {
            currentNumId = nil
        } else if local == "num" {
            currentInstance = nil
        }
    }
}

// MARK: - Relationships parser

private final class DocxRelsParser: NSObject, XMLParserDelegate {
    private let xml: String
    var relationships: [String: String] = [:]

    init(xml: String) { self.xml = xml }

    func parse() {
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "Relationship" {
            if let id = attributes["Id"], let target = attributes["Target"] {
                relationships[id] = target
            }
        }
    }
}

// MARK: - Document parser

private final class DocxDocumentParser: NSObject, XMLParserDelegate {
    private let xml: String
    private let headingStyles: Set<String>
    private let headingLevels: [String: Int]
    private let numberingFormats: [String: [Int: DocxParser.NumberingLevel]]
    private let relationships: [String: String]

    var markdown = ""
    var imageCount = 0

    private var paragraphStyle: String?
    private var isBold = false
    private var isItalic = false
    private var hyperlink: String?
    private var currentText = ""
    private var inParagraph = false
    private var inRun = false
    private var inHyperlink = false
    private var hyperlinkStart = 0
    private var lastBlockWasList = false
    private var lastListNumId: String?

    private var listNumId: String?
    private var listLevel: Int?

    private var inTable = false
    private var tableRows: [[String]] = []
    private var currentRow: [String] = []
    private var currentCell = ""
    private var inTableCell = false
    private var cellParagraphCount = 0

    private var elementStack: [String] = []

    init(xml: String, headingStyles: Set<String>, headingLevels: [String: Int],
         numberingFormats: [String: [Int: DocxParser.NumberingLevel]], relationships: [String: String]) {
        self.xml = xml
        self.headingStyles = headingStyles
        self.headingLevels = headingLevels
        self.numberingFormats = numberingFormats
        self.relationships = relationships
    }

    func parse() {
        let parser = XMLParser(data: Data(xml.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        let local = element.components(separatedBy: ":").last ?? element
        elementStack.append(local)

        switch local {
        case "p":
            inParagraph = true
            paragraphStyle = nil
            listNumId = nil
            listLevel = nil
            currentText = ""
        case "pStyle":
            paragraphStyle = attributes["w:val"]
        case "numId":
            listNumId = attributes["w:val"]
        case "ilvl":
            if let val = attributes["w:val"] { listLevel = Int(val) }
        case "r":
            inRun = true
            isBold = false
            isItalic = false
        case "b":
            if inRun, attributes["w:val"] != "0" { isBold = true }
        case "i":
            if inRun, attributes["w:val"] != "0" { isItalic = true }
        case "hyperlink":
            inHyperlink = true
            hyperlinkStart = inTableCell ? currentCell.count : currentText.count
            if let rId = attributes["r:id"] {
                hyperlink = relationships[rId]
            }
        case "t":
            break
        case "br":
            if inRun { currentText += "\n" }
        case "drawing", "pict":
            imageCount += 1
        case "tbl":
            inTable = true
            tableRows = []
        case "tr":
            currentRow = []
        case "tc":
            inTableCell = true
            currentCell = ""
            cellParagraphCount = 0
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inRun, elementStack.last == "t" else { return }
        var text = string
        if isBold, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            text = "**\(text.trimmingCharacters(in: .whitespaces))**"
            let lead = String(string.prefix { $0 == " " })
            let trail = String(string.reversed().prefix { $0 == " " })
            text = lead + text + trail
        }
        if isItalic, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let content = trimmed.replacingOccurrences(of: "**", with: "")
            if isBold {
                text = String(text.prefix { $0 == " " }) + "**_" + content + "_**" + String(text.reversed().prefix { $0 == " " })
            } else {
                text = String(string.prefix { $0 == " " }) + "_" + text.trimmingCharacters(in: .whitespaces) + "_" + String(string.reversed().prefix { $0 == " " })
            }
        }
        if inTableCell {
            currentCell += text
        } else {
            currentText += text
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let local = element.components(separatedBy: ":").last ?? element
        if !elementStack.isEmpty { elementStack.removeLast() }

        switch local {
        case "r":
            inRun = false
            isBold = false
            isItalic = false
        case "hyperlink":
            if let url = hyperlink {
                // Only the text inside this hyperlink becomes the link label.
                if inTableCell {
                    let head = String(currentCell.prefix(hyperlinkStart))
                    let label = String(currentCell.dropFirst(hyperlinkStart))
                    if !label.isEmpty { currentCell = head + "[\(label)](\(url))" }
                } else {
                    let head = String(currentText.prefix(hyperlinkStart))
                    let label = String(currentText.dropFirst(hyperlinkStart))
                    if !label.isEmpty { currentText = head + "[\(label)](\(url))" }
                }
            }
            inHyperlink = false
            hyperlink = nil
        case "p":
            if inTableCell {
                cellParagraphCount += 1
                if cellParagraphCount > 1 { currentCell += " " }
            } else {
                flushParagraph()
            }
            inParagraph = false
        case "tc":
            inTableCell = false
            currentRow.append(currentCell.trimmingCharacters(in: .whitespacesAndNewlines))
        case "tr":
            if !currentRow.isEmpty { tableRows.append(currentRow) }
        case "tbl":
            inTable = false
            if !tableRows.isEmpty {
                endListIfNeeded()
                markdown += MarkdownTable.markdown(tableRows) + "\n"
            }
            tableRows = []
        default:
            break
        }
    }

    private static let quoteStyles: Set<String> = ["blocktext", "quote", "intensequote", "blockquote"]

    /// Ends a list with a blank line so the next block isn't absorbed into the last item.
    private func endListIfNeeded() {
        if lastBlockWasList {
            markdown += "\n"
            lastBlockWasList = false
            lastListNumId = nil
        }
    }

    private func flushParagraph() {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        currentText = ""
        guard !text.isEmpty || listNumId != nil else { return }

        if let style = paragraphStyle, headingStyles.contains(style) {
            let level = headingLevels[style] ?? 1
            let clean = text.replacingOccurrences(of: "**", with: "")
            endListIfNeeded()
            markdown += String(repeating: "#", count: level) + " " + clean + "\n\n"
        } else if let numId = listNumId, numId != "0" {
            let level = listLevel ?? 0
            let indent = String(repeating: "  ", count: level)
            let format = numberingFormats[numId]?[level]?.format ?? "bullet"
            let marker = format == "bullet" ? "- " : "1. "
            // A different list type at the top level starts a new list.
            if lastBlockWasList, level == 0, let previous = lastListNumId, previous != numId,
               (numberingFormats[previous]?[0]?.format == "bullet") != (format == "bullet") {
                markdown += "\n"
            }
            markdown += indent + marker + text + "\n"
            lastBlockWasList = true
            if level == 0 { lastListNumId = numId }
        } else if let style = paragraphStyle, Self.quoteStyles.contains(style.lowercased()) {
            endListIfNeeded()
            markdown += "> " + text.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n"
        } else {
            endListIfNeeded()
            markdown += text + "\n\n"
        }
    }
}
