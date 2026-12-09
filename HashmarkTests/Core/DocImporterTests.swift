import XCTest
import AppKit
@testable import HashmarkCore

final class DocImporterTests: XCTestCase {

    func testBasicDocRoundtrip() throws {
        let data = try makeDoc("Hello from a doc file.")
        let result = try DocImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("Hello"), result.markdown)
    }

    func testBoldText() throws {
        let attrStr = NSMutableAttributedString()
        attrStr.append(NSAttributedString(string: "Normal ", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        attrStr.append(NSAttributedString(string: "bold", attributes: [.font: NSFont.boldSystemFont(ofSize: 12)]))
        attrStr.append(NSAttributedString(string: " text.", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        let data = try docData(attrStr)
        let result = try DocImporter.convert(data).get()
        XCTAssertTrue(result.markdown.contains("**bold**"), result.markdown)
    }

    func testCorruptDataFails() {
        let result = DocImporter.convert(Data("not a doc".utf8))
        if case .failure(let error) = result {
            XCTAssertEqual(error, .corrupt)
        } else {
            XCTFail("Expected corrupt failure")
        }
    }

    func testEmptyDocFails() throws {
        let attrStr = NSAttributedString(string: "")
        let data = try docData(attrStr)
        let result = DocImporter.convert(data)
        if case .failure(let error) = result {
            XCTAssertTrue(error == .empty || error == .corrupt, "\(error)")
        } else {
            XCTFail("Expected failure for empty doc")
        }
    }

    private func makeDoc(_ text: String) throws -> Data {
        let attrStr = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)])
        return try docData(attrStr)
    }

    private func docData(_ attrStr: NSAttributedString) throws -> Data {
        let range = NSRange(location: 0, length: attrStr.length)
        return try attrStr.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.docFormat])
    }
}
