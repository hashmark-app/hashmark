import AppKit
import CoreGraphics
import Vision

public enum OCRImporter {
    public static let maxBitmapLongSide: CGFloat = 4000

    public static func recognizeText(
        in image: CGImage,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        let scaled = scaleIfNeeded(image)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: scaled, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }

        guard let observations = request.results else { return nil }
        let lines = observations.compactMap { $0.topCandidates(1).first?.string }
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "\n")
    }

    public static func recognizeText(
        in imageData: Data,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        guard let image = NSImage(data: imageData),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return recognizeText(in: cgImage, cancel: cancel)
    }

    public static func recognizePDFPage(
        _ page: NSObject,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        guard let pdfPage = page as? PDFKit.PDFPage else { return nil }
        let bounds = pdfPage.bounds(for: .mediaBox)
        let scale = min(maxBitmapLongSide / max(bounds.width, bounds.height), 4.0)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)

        guard let context = CGContext(
            data: nil,
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.setFillColor(CGColor.white)
        context.fill(CGRect(origin: .zero, size: size))
        context.scaleBy(x: scale, y: scale)
        pdfPage.draw(with: .mediaBox, to: context)

        guard let cgImage = context.makeImage() else { return nil }
        return recognizeText(in: cgImage, cancel: cancel)
    }

    // TODO: RecognizeDocumentsRequest for macOS 26+ — check at build time whether the SDK
    // includes this API. If available, add behind #available(macOS 26, *) for structured
    // recognition (paragraphs, lists, tables).

    private static func scaleIfNeeded(_ image: CGImage) -> CGImage {
        let longSide = max(CGFloat(image.width), CGFloat(image.height))
        guard longSide > maxBitmapLongSide else { return image }
        let scale = maxBitmapLongSide / longSide
        let newWidth = Int(CGFloat(image.width) * scale)
        let newHeight = Int(CGFloat(image.height) * scale)
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage() ?? image
    }
}

import PDFKit
