import QuickLookThumbnailing
import UIKit
import XCTest

/// Files asks the embedded thumbnail extension for a Markdown icon. The thumbnail
/// representation is the rendered page. The icon representation is the system's plain-text glyph.
final class QuickLookUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testFilesThumbnailIsRenderedNotPlainText() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Tidepool-\(UUID().uuidString).md")
        var markdown = """
        # Tidepool

        A rendered heading, not the source line.

        ## Install

        Add the package, then import Tidepool.

        """
        let paragraph = "The tide table lists height and time for every station on the coast. "
        while markdown.utf8.count < 1_048_576 { markdown += paragraph }
        try Data(markdown.utf8).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 240, height: 320),
            scale: 2,
            representationTypes: .all
        )
        let expectation = expectation(description: "thumbnail")
        var representations: [QLThumbnailRepresentation] = []
        var failure: Error?
        QLThumbnailGenerator.shared.generateRepresentations(for: request) { rep, type, error in
            if let rep { representations.append(rep) }
            if let error, (error as NSError).code != 2 { failure = error }
            // Raw value 0 is the system's plain-text icon, and it arrives with a "no cached
            // thumbnail" error. 2 is the extension's page. Wait for that, not for the error.
            if type.rawValue == 2 { expectation.fulfill() }
        }
        wait(for: [expectation], timeout: 45)

        let rendered = try XCTUnwrap(representations.first { $0.type.rawValue == 2 },
                                     "Files returned no rendered thumbnail: \(representations.map(\.type.rawValue)) \(String(describing: failure))")
        let attachment = XCTAttachment(image: rendered.uiImage)
        attachment.name = "files-thumbnail"
        attachment.lifetime = .keepAlways
        add(attachment)
        let traits = Self.pageTraits(of: rendered.uiImage)
        print("FILES-THUMBNAIL \(traits) bytes \(rendered.uiImage.pngData()?.count ?? 0)")
        // A plain-text glyph is a few kilobytes of one mark. A rendered page is the document.
        XCTAssertGreaterThan(rendered.uiImage.pngData()?.count ?? 0, 15_000, "plain-text glyph, not a rendered page")
        XCTAssertGreaterThan(traits.distinctColors, 6, "a rendered page uses the stylesheet: \(traits)")
        XCTAssertLessThan(traits.topInk, 0.35, "a rendered page is mostly background: \(traits)")
        XCTAssertFalse(traits.looksLikePlainTextGlyph, "plain-text glyph, not a rendered page: \(traits)")
    }

    private struct PageTraits: CustomStringConvertible {
        var headingWeight: CGFloat
        var bodyWeight: CGFloat
        var distinctColors: Int
        var topInk: CGFloat
        var weightRatio: CGFloat { bodyWeight > 0 ? headingWeight / bodyWeight : 0 }
        /// The system plain-text glyph is a small mark in a sea of one background color.
        var looksLikePlainTextGlyph: Bool { distinctColors < 6 && topInk < 0.02 }
        var description: String { "heading \(headingWeight) body \(bodyWeight) colors \(distinctColors) ink \(topInk)" }
    }

    private static func pageTraits(of image: UIImage) -> PageTraits {
        let canvas = CGSize(width: 120, height: 160)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
            UIColor.white.setFill()
            UIBezierPath(rect: CGRect(origin: .zero, size: canvas)).fill()
            image.draw(in: CGRect(origin: .zero, size: canvas))
        }
        guard let cg = rendered.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return PageTraits(headingWeight: 0, bodyWeight: 0, distinctColors: 0, topInk: 1)
        }
        let width = cg.width
        let height = cg.height
        let rowBytes = cg.bytesPerRow
        func pixel(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
            let offset = y * rowBytes + x * 4
            return (bytes[offset], bytes[offset + 1], bytes[offset + 2])
        }
        // Ink is anything far from the page's own background (top-left corner), so a dark
        // page, drawn when the system is in Dark Mode, measures the same as a light one.
        let background = pixel(1, 1)
        func isInk(_ p: (UInt8, UInt8, UInt8), by threshold: Int) -> Bool {
            max(abs(Int(p.0) - Int(background.0)), abs(Int(p.1) - Int(background.1)), abs(Int(p.2) - Int(background.2))) > threshold
        }
        func weight(from y0: Int, to y1: Int) -> CGFloat {
            var dark = 0
            var count = 0
            var y = y0
            while y < y1 {
                var x = 4
                while x < width - 4 {
                    if isInk(pixel(x, y), by: 75) { dark += 1 }
                    count += 1
                    x += 2
                }
                y += 2
            }
            return count == 0 ? 0 : CGFloat(dark) / CGFloat(count)
        }
        var colors = Set<Int>()
        var ink = 0
        var samples = 0
        var y = 8
        while y < height / 3 {
            var x = 4
            while x < width - 4 {
                let (r, g, b) = pixel(x, y)
                colors.insert((Int(r / 24) << 16) | (Int(g / 24) << 8) | Int(b / 24))
                if isInk((r, g, b), by: 45) { ink += 1 }
                samples += 1
                x += 3
            }
            y += 3
        }
        return PageTraits(
            headingWeight: weight(from: Int(Double(height) * 0.04), to: Int(Double(height) * 0.22)),
            bodyWeight: weight(from: Int(Double(height) * 0.28), to: Int(Double(height) * 0.55)),
            distinctColors: colors.count,
            topInk: samples == 0 ? 1 : CGFloat(ink) / CGFloat(samples)
        )
    }
}
