import XCTest
import AppKit
import CoreGraphics
@testable import HashmarkCore

final class OCRImporterTests: XCTestCase {

    override func setUpWithError() throws {
        try skipUnlessVisionCanRecognizeText()
    }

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

}

/// GitHub's macOS runner is a virtual machine without a Neural Engine, and Vision's text
/// recognition fails there (it can't compile its model), even on the CPU. Probe with a known
/// image: when Vision can't read it, OCR isn't available on this machine, so skip rather than
/// fail. On a real Mac the probe reads the text and the tests run.
func skipUnlessVisionCanRecognizeText() throws {
    let text = OCRImporter.recognizeText(in: renderText("Probe text 123")) ?? ""
    try XCTSkipUnless(text.lowercased().contains("probe"),
                      "Vision text recognition isn't available on this machine (it returned \(text.isEmpty ? "nothing" : "\(text)") for a known image), so the OCR tests can't run here.")
}

func renderText(_ text: String) -> CGImage {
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
