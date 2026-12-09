import Foundation

public enum EpubImporter {
    public static let maxSpineItems = 500
    public static let maxDecompressedContent = 64 * 1024 * 1024

    public static func convert(
        _ data: Data,
        progress: Importer.ProgressCallback? = nil,
        cancel: (() -> Bool)? = nil
    ) -> Result<ImportResult, ImportFailure> {
        let zip: ZipReader
        do { zip = try ZipReader(data: data, maxUncompressedBytes: maxDecompressedContent) } catch let e as ImportFailure { return .failure(e) } catch { return .failure(.corrupt) }

        checkMimetype(zip)

        if let drmError = detectDRM(zip) { return .failure(drmError) }

        guard let containerEntry = zip.entry(named: "META-INF/container.xml") else { return .failure(.corrupt) }
        let containerXML: String
        do { containerXML = try zip.readString(containerEntry) } catch { return .failure(.corrupt) }

        guard let opfPath = parseContainerXML(containerXML) else { return .failure(.corrupt) }
        guard let opfEntry = zip.entry(named: opfPath) else { return .failure(.corrupt) }
        let opfXML: String
        do { opfXML = try zip.readString(opfEntry) } catch { return .failure(.corrupt) }

        let opfDir = (opfPath as NSString).deletingLastPathComponent
        let opf = OPFParser(xml: opfXML, basePath: opfDir)
        opf.parse()

        guard !opf.spineItems.isEmpty else { return .failure(.empty) }
        let chapters = opf.spineItems.prefix(maxSpineItems)

        let navTitles = loadNavTitles(zip: zip, opf: opf)

        var sections: [String] = []
        var imageCount = 0
        var skippedChapters = 0

        var remainingBytes = maxDecompressedContent
        var visited = 0
        for (index, item) in chapters.enumerated() {
            progress?(index + 1, chapters.count)
            if cancel?() == true { return .failure(.cancelled) }
            visited = index + 1
            guard let href = opf.manifest[item.idref] else { skippedChapters += 1; continue }
            let entryPath = opfDir.isEmpty ? href : opfDir + "/" + href
            guard let entry = zip.entry(named: entryPath) else { skippedChapters += 1; continue }

            let size = Int(entry.uncompressedSize)
            guard size <= remainingBytes else {
                visited = index
                break
            }
            remainingBytes -= size
            let chapterHTML: String
            do {
                chapterHTML = try zip.readString(entry)
            } catch {
                skippedChapters += 1
                continue
            }

            let chapterImages = countImages(in: chapterHTML)
            imageCount += chapterImages

            let converted = HTMLToMarkdown.convertForImport(chapterHTML)
            switch converted {
            case .success(let md):
                var section = md
                if let title = navTitles[href], !section.hasPrefix("# "), !section.hasPrefix("## ") {
                    section = "## " + title + "\n\n" + section
                }
                sections.append(section)
            case .failure:
                skippedChapters += 1
            }
        }

        let markdown = sections.joined(separator: "\n\n---\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty else { return .failure(.empty) }

        var notes: [ImportResult.Note] = []
        if visited < opf.spineItems.count { notes.append(.truncatedAtChapter(visited)) }
        if imageCount > 0 { notes.append(.skippedImages(imageCount)) }
        if skippedChapters > 0 { notes.append(.skippedChapters(skippedChapters)) }
        return .success(ImportResult(markdown: markdown, notes: notes))
    }

    private static func checkMimetype(_ zip: ZipReader) {
        guard let entry = zip.entry(named: "mimetype"),
              let content = try? zip.readString(entry) else { return }
        _ = content.trimmingCharacters(in: .whitespacesAndNewlines) == "application/epub+zip"
    }

    private static func detectDRM(_ zip: ZipReader) -> ImportFailure? {
        if zip.entry(named: "META-INF/license.lcpl") != nil { return .drm }
        if zip.entry(named: "license.lcpl") != nil { return .drm }
        if zip.entry(named: "META-INF/sinf.xml") != nil { return .drm }

        if let rightsEntry = zip.entry(named: "META-INF/rights.xml"),
           let rightsXML = try? zip.readString(rightsEntry),
           rightsXML.contains("adobe.com") || rightsXML.contains("adept") {
            return .drm
        }

        guard let encEntry = zip.entry(named: "META-INF/encryption.xml"),
              let encXML = try? zip.readString(encEntry) else { return nil }

        let parser = EncryptionParser(xml: encXML)
        parser.parse()
        for item in parser.encryptedItems {
            if isFontObfuscation(item.algorithm) { continue }
            if isContentDocument(item.uri) { return .drm }
        }

        return nil
    }

    private static let fontObfuscationAlgorithms: Set<String> = [
        "http://www.idpf.org/2008/embedding",
        "http://ns.adobe.com/pdf/enc#RC",
    ]

    private static func isFontObfuscation(_ algorithm: String) -> Bool {
        fontObfuscationAlgorithms.contains(algorithm)
    }

    private static func isContentDocument(_ uri: String) -> Bool {
        let lower = uri.lowercased()
        return lower.hasSuffix(".xhtml") || lower.hasSuffix(".html") || lower.hasSuffix(".htm") || lower.hasSuffix(".xml")
    }

    private static func parseContainerXML(_ xml: String) -> String? {
        let parser = ContainerParser(xml: xml)
        parser.parse()
        return parser.opfPath
    }

    private static func loadNavTitles(zip: ZipReader, opf: OPFParser) -> [String: String] {
        if let navHref = opf.navHref {
            let navPath = opf.basePath.isEmpty ? navHref : opf.basePath + "/" + navHref
            if let entry = zip.entry(named: navPath), let html = try? zip.readString(entry) {
                let parser = NavParser(html: html)
                return parser.titles
            }
        }
        if let ncxHref = opf.ncxHref {
            let ncxPath = opf.basePath.isEmpty ? ncxHref : opf.basePath + "/" + ncxHref
            if let entry = zip.entry(named: ncxPath), let xml = try? zip.readString(entry) {
                let parser = NCXParser(xml: xml)
                parser.parse()
                return parser.titles
            }
        }
        return [:]
    }

    private static func countImages(in html: String) -> Int {
        let lower = html.lowercased()
        var count = 0
        var searchRange = lower.startIndex..<lower.endIndex
        while let range = lower.range(of: "<img", range: searchRange) {
            count += 1
            searchRange = range.upperBound..<lower.endIndex
        }
        searchRange = lower.startIndex..<lower.endIndex
        while let range = lower.range(of: "<svg", range: searchRange) {
            count += 1
            searchRange = range.upperBound..<lower.endIndex
        }
        return count
    }
}

// MARK: - Container parser

private final class ContainerParser: NSObject, XMLParserDelegate {
    private let xml: String
    var opfPath: String?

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
        if local == "rootfile", opfPath == nil {
            opfPath = attributes["full-path"]
        }
    }
}

// MARK: - OPF parser

final class OPFParser: NSObject, XMLParserDelegate {
    private let xml: String
    let basePath: String
    var manifest: [String: String] = [:]
    var spineItems: [SpineItem] = []
    var navHref: String?
    var ncxHref: String?

    struct SpineItem {
        let idref: String
        let linear: Bool
    }

    private var mediaTypes: [String: String] = [:]

    init(xml: String, basePath: String) {
        self.xml = xml
        self.basePath = basePath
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
        if local == "item" {
            if let id = attributes["id"], let href = attributes["href"] {
                manifest[id] = href
                let mediaType = attributes["media-type"] ?? ""
                mediaTypes[id] = mediaType
                let properties = attributes["properties"] ?? ""
                if properties.contains("nav") { navHref = href }
                if mediaType == "application/x-dtbncx+xml" { ncxHref = href }
            }
        } else if local == "itemref" {
            if let idref = attributes["idref"] {
                let linear = attributes["linear"] != "no"
                spineItems.append(SpineItem(idref: idref, linear: linear))
            }
        } else if local == "spine" {
            if let toc = attributes["toc"] { ncxHref = ncxHref ?? manifest[toc] }
        }
    }
}

// MARK: - Encryption parser

private final class EncryptionParser: NSObject, XMLParserDelegate {
    private let xml: String
    var encryptedItems: [EncryptedItem] = []

    struct EncryptedItem {
        let algorithm: String
        let uri: String
    }

    private var currentAlgorithm: String?
    private var currentURI: String?
    private var inEncryptedData = false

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
        if local == "EncryptedData" {
            inEncryptedData = true
            currentAlgorithm = nil
            currentURI = nil
        } else if local == "EncryptionMethod", inEncryptedData {
            currentAlgorithm = attributes["Algorithm"]
        } else if local == "CipherReference", inEncryptedData {
            currentURI = attributes["URI"]
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "EncryptedData", inEncryptedData {
            if let algo = currentAlgorithm, let uri = currentURI {
                encryptedItems.append(EncryptedItem(algorithm: algo, uri: uri))
            }
            inEncryptedData = false
        }
    }
}

// MARK: - Nav parser (EPUB 3)

private final class NavParser {
    private let html: String
    var titles: [String: String] = [:]

    init(html: String) {
        self.html = html
        parseSimple()
    }

    private func parseSimple() {
        let lower = html
        var searchRange = lower.startIndex..<lower.endIndex
        while let aStart = lower.range(of: "<a", range: searchRange) {
            guard let tagEnd = lower.range(of: ">", range: aStart.upperBound..<lower.endIndex) else { break }
            guard let closeA = lower.range(of: "</a>", options: .caseInsensitive, range: tagEnd.upperBound..<lower.endIndex) else { break }

            let tagContent = String(lower[aStart.lowerBound..<tagEnd.upperBound])
            let linkText = String(lower[tagEnd.upperBound..<closeA.lowerBound])
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let hrefRange = tagContent.range(of: #"href="([^"]*)"#, options: .regularExpression) {
                let raw = String(tagContent[hrefRange])
                let href = raw.replacingOccurrences(of: "href=\"", with: "").replacingOccurrences(of: "\"", with: "")
                    .components(separatedBy: "#").first ?? ""
                if !href.isEmpty, !linkText.isEmpty {
                    titles[href] = linkText
                }
            }
            searchRange = closeA.upperBound..<lower.endIndex
        }
    }
}

// MARK: - NCX parser (EPUB 2)

private final class NCXParser: NSObject, XMLParserDelegate {
    private let xml: String
    var titles: [String: String] = [:]

    private var currentSrc: String?
    private var currentText = ""
    private var inText = false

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
        if local == "content" {
            currentSrc = attributes["src"]?.components(separatedBy: "#").first
        } else if local == "text" {
            inText = true
            currentText = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { currentText += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let local = element.components(separatedBy: ":").last ?? element
        if local == "text" {
            inText = false
        } else if local == "navPoint" {
            if let src = currentSrc {
                let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { titles[src] = text }
            }
            currentSrc = nil
            currentText = ""
        }
    }
}
