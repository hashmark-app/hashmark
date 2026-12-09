import XCTest
@testable import HashmarkCore

final class EpubImporterTests: XCTestCase {

    func testMinimalEpub3() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><h1>Chapter One</h1><p>Hello world.</p></body></html>")
        epub.addChapter(id: "ch2", href: "ch2.xhtml", html: "<html><body><h1>Chapter Two</h1><p>Goodbye world.</p></body></html>")
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertTrue(result.markdown.contains("# Chapter One"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Hello world."), result.markdown)
        XCTAssertTrue(result.markdown.contains("# Chapter Two"), result.markdown)
        XCTAssertTrue(result.markdown.contains("Goodbye world."), result.markdown)
    }

    func testChaptersJoinedWithSeparator() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>First.</p></body></html>")
        epub.addChapter(id: "ch2", href: "ch2.xhtml", html: "<html><body><p>Second.</p></body></html>")
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertTrue(result.markdown.contains("---"), "Chapters should be separated")
    }

    func testNavTitlesInjected() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>No heading here.</p></body></html>")
        epub.navTitles = ["ch1.xhtml": "My Chapter Title"]
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertTrue(result.markdown.contains("## My Chapter Title"), result.markdown)
    }

    func testImagesCounted() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: """
        <html><body><p>Text</p><img src="a.png" alt="photo"/><img src="b.jpg"/></body></html>
        """)
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertEqual(result.notes, [.skippedImages(2)])
    }

    func testFontObfuscationOnlyNotDRM() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>Content.</p></body></html>")
        epub.encryptionXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <EncryptedData>
            <EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/>
            <CipherData><CipherReference URI="fonts/myfont.otf"/></CipherData>
        </EncryptedData>
        </encryption>
        """
        let result = EpubImporter.convert(epub.build())
        XCTAssertNotNil(try? result.get(), "Font obfuscation alone should not be DRM")
    }

    func testDRMEncryptedContentDocument() {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>Encrypted.</p></body></html>")
        epub.encryptionXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
        <EncryptedData>
            <EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/>
            <CipherData><CipherReference URI="ch1.xhtml"/></CipherData>
        </EncryptedData>
        </encryption>
        """
        let result = EpubImporter.convert(epub.build())
        XCTAssertEqual(result, .failure(.drm))
    }

    func testDRMLicenseLCPL() {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>LCP.</p></body></html>")
        epub.hasLCPL = true
        let result = EpubImporter.convert(epub.build())
        XCTAssertEqual(result, .failure(.drm))
    }

    func testDRMSinfXML() {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>FairPlay.</p></body></html>")
        epub.hasSinf = true
        let result = EpubImporter.convert(epub.build())
        XCTAssertEqual(result, .failure(.drm))
    }

    func testDRMADEPTRightsXML() {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>ADEPT.</p></body></html>")
        epub.rightsXML = "<rights xmlns=\"http://ns.adobe.com/adept\"><license/></rights>"
        let result = EpubImporter.convert(epub.build())
        XCTAssertEqual(result, .failure(.drm))
    }

    func testMissingContainerXML() {
        let zip = ZipBuilder()
        zip.addStored(path: "mimetype", data: Data("application/epub+zip".utf8))
        let result = EpubImporter.convert(zip.build())
        XCTAssertEqual(result, .failure(.corrupt))
    }

    func testMissingChapterSkipped() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>Present.</p></body></html>")
        epub.addSpineRef(id: "ch2", href: "missing.xhtml")
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertTrue(result.markdown.contains("Present."))
        XCTAssertEqual(result.notes.first { if case .skippedChapters = $0 { return true }; return false },
                       .skippedChapters(1))
    }

    func testCorruptDataFails() {
        let result = EpubImporter.convert(Data("not an epub".utf8))
        XCTAssertEqual(result, .failure(.corrupt))
    }

    func testEpub2WithNCX() throws {
        let epub = EpubBuilder()
        epub.addChapter(id: "ch1", href: "ch1.xhtml", html: "<html><body><p>No heading.</p></body></html>")
        epub.useNCX = true
        epub.ncxTitles = ["ch1.xhtml": "NCX Chapter"]
        let result = try EpubImporter.convert(epub.build()).get()
        XCTAssertTrue(result.markdown.contains("## NCX Chapter"), result.markdown)
    }
}

private class EpubBuilder {
    struct Chapter {
        let id: String
        let href: String
        let html: String
    }

    var chapters: [Chapter] = []
    var extraSpineRefs: [(id: String, href: String)] = []
    var navTitles: [String: String] = [:]
    var ncxTitles: [String: String] = [:]
    var encryptionXML: String?
    var hasLCPL = false
    var hasSinf = false
    var rightsXML: String?
    var useNCX = false

    func addChapter(id: String, href: String, html: String) {
        chapters.append(Chapter(id: id, href: href, html: html))
    }

    func addSpineRef(id: String, href: String) {
        extraSpineRefs.append((id: id, href: href))
    }

    func build() -> Data {
        let zip = ZipBuilder()
        zip.addStored(path: "mimetype", data: Data("application/epub+zip".utf8))

        let container = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
        <rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
        zip.addStored(path: "META-INF/container.xml", data: Data(container.utf8))

        if let enc = encryptionXML {
            zip.addStored(path: "META-INF/encryption.xml", data: Data(enc.utf8))
        }
        if hasLCPL {
            zip.addStored(path: "META-INF/license.lcpl", data: Data("{}".utf8))
        }
        if hasSinf {
            zip.addStored(path: "META-INF/sinf.xml", data: Data("<sinf/>".utf8))
        }
        if let rights = rightsXML {
            zip.addStored(path: "META-INF/rights.xml", data: Data(rights.utf8))
        }

        var manifestItems = ""
        var spineItems = ""

        for ch in chapters {
            manifestItems += "<item id=\"\(ch.id)\" href=\"\(ch.href)\" media-type=\"application/xhtml+xml\"/>"
            spineItems += "<itemref idref=\"\(ch.id)\"/>"
            zip.addStored(path: ch.href, data: Data(ch.html.utf8))
        }

        for ref in extraSpineRefs {
            manifestItems += "<item id=\"\(ref.id)\" href=\"\(ref.href)\" media-type=\"application/xhtml+xml\"/>"
            spineItems += "<itemref idref=\"\(ref.id)\"/>"
        }

        if !navTitles.isEmpty {
            var navHTML = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><nav epub:type=\"toc\"><ol>"
            for (href, title) in navTitles {
                navHTML += "<li><a href=\"\(href)\">\(title)</a></li>"
            }
            navHTML += "</ol></nav></body></html>"
            manifestItems += "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>"
            zip.addStored(path: "nav.xhtml", data: Data(navHTML.utf8))
        }

        if useNCX {
            var ncxXML = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><ncx xmlns=\"http://www.daisy.org/z3986/2005/ncx/\"><navMap>"
            for (href, title) in ncxTitles {
                ncxXML += "<navPoint><navLabel><text>\(title)</text></navLabel><content src=\"\(href)\"/></navPoint>"
            }
            ncxXML += "</navMap></ncx>"
            manifestItems += "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
            zip.addStored(path: "toc.ncx", data: Data(ncxXML.utf8))
        }

        let tocAttr = useNCX ? " toc=\"ncx\"" : ""
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
        <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Test</dc:title></metadata>
        <manifest>\(manifestItems)</manifest>
        <spine\(tocAttr)>\(spineItems)</spine>
        </package>
        """
        zip.addStored(path: "content.opf", data: Data(opf.utf8))

        return zip.build()
    }
}
