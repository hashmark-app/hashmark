import XCTest
import AppKit
@testable import HashmarkCore

final class RtfImporterTests: XCTestCase {

    func testBasicRTF() throws {
        let data = try makeRTF("Hello from RTF.")
        let result = try RtfImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("Hello"), result.markdown)
    }

    func testBoldInRTF() throws {
        let attrStr = NSMutableAttributedString()
        attrStr.append(NSAttributedString(string: "Normal ", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        attrStr.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
        let data = try rtfData(attrStr)
        let result = try RtfImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("**bold**"), result.markdown)
    }

    func testCorruptRTF() {
        let result = RtfImporter.convert(Data("not rtf".utf8))
        if case .failure(let error) = result {
            XCTAssertEqual(error, .corrupt)
        } else {
            XCTFail("Expected corrupt failure")
        }
    }

    func testRTFDWithAttachments() throws {
        let attrStr = NSMutableAttributedString(string: "Before image. ", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        let attachment = NSTextAttachment()
        attachment.image = NSImage(size: NSSize(width: 10, height: 10))
        attrStr.append(NSAttributedString(attachment: attachment))
        attrStr.append(NSAttributedString(string: " After image.", attributes: [.font: NSFont.systemFont(ofSize: 12)]))

        guard let data = try? attrStr.rtfdFileWrapper(from: NSRange(location: 0, length: attrStr.length), documentAttributes: [:]) else {
            XCTFail("Could not create RTFD wrapper")
            return
        }
        let result = try RtfImporter.convertRTFD(data).get()
        XCTAssertTrue(result.markdown.contains("Before") || result.markdown.contains("After"), result.markdown)
        if let imgNote = result.notes.first {
            if case .skippedImages(let count) = imgNote {
                XCTAssertGreaterThan(count, 0)
            }
        }
    }

    private func makeRTF(_ text: String) throws -> Data {
        let attrStr = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        return try rtfData(attrStr)
    }

    private func rtfData(_ attrStr: NSAttributedString) throws -> Data {
        try attrStr.data(from: NSRange(location: 0, length: attrStr.length),
                         documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }
}
