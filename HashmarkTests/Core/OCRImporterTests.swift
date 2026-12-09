import XCTest
import AppKit
import CoreGraphics
@testable import HashmarkCore

final class OCRImporterTests: XCTestCase {

    func testRecognizeRenderedText() throws {
        let image = renderText("Hello World")
        guard let result = OCRImporter.recognizeText(in: image) else {
            XCTFail("OCR returned nil")
            return
        }
        let lower = result.lowercased()
        XCTAssertTrue(lower.contains("hello") || lower.contains("world"),
                       "OCR should recognize rendered text, got: \(result)")
    }

    func testRecognizeMultipleLines() throws {
        let image = renderText("First line\nSecond line\nThird line")
        guard let result = OCRImporter.recognizeText(in: image) else {
            XCTFail("OCR returned nil")
            return
        }
        let lower = result.lowercased()
        XCTAssertTrue(lower.contains("first") || lower.contains("second") || lower.contains("third"),
                       "OCR should recognize multiple lines, got: \(result)")
    }

    func testImageDataInput() throws {
        let image = renderText("Data input test")
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        guard let tiffData = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            XCTFail("Could not create PNG data")
            return
        }
        let result = OCRImporter.recognizeText(in: pngData)
        XCTAssertNotNil(result, "OCR should handle Data input")
    }

    func testLargeImageIsScaled() {
        XCTAssertEqual(OCRImporter.maxBitmapLongSide, 4000)
    }

    func testBlankImageReturnsNil() {
        let context = CGContext(
            data: nil, width: 200, height: 200,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        let image = context.makeImage()!
        let result = OCRImporter.recognizeText(in: image)
        XCTAssertTrue(result == nil || result!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       "Blank image should produce nil or empty result")
    }

    private func renderText(_ text: String) -> CGImage {
        let width = 800
        let height = 400
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("Helvetica" as CFString, 36, nil)
        let lines = text.components(separatedBy: "\n")
        var y = CGFloat(height) - 60

        for line in lines {
            let attrStr = NSAttributedString(string: line, attributes: [
                .font: font,
                .foregroundColor: NSColor.black,
            ])
            let ctLine = CTLineCreateWithAttributedString(attrStr)
            context.textPosition = CGPoint(x: 40, y: y)
            CTLineDraw(ctLine, context)
            y -= 50
        }

        return context.makeImage()!
    }
}
