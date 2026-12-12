import AppKit
import CoreGraphics
import ImageIO
import PDFKit
import CoreML
import Vision

public enum OCRImporter {
    public static let maxBitmapLongSide: CGFloat = 4000

    public static func recognizeText(
        in image: CGImage,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        try? recognize(image, cancel: cancel).get()
    }

    private static func recognize(_ image: CGImage, cancel: (() -> Bool)?) -> Result<String, ImportFailure> {
        guard cancel?() != true else { return .failure(.cancelled) }
        guard let scaled = scaleIfNeeded(image) else { return .failure(.recognitionFailed) }
        var outcome = performRecognition(scaled, cpuOnly: false)
        // Virtual machines have no Neural Engine. There Vision can't compile its text
        // recognition model for the accelerator and fails (or finds nothing), while the
        // same request on the CPU works. Try the CPU once before giving up.
        var foundText = false
        if case .success(let lines) = outcome { foundText = !lines.isEmpty }
        if !foundText {
            if cancel?() == true { return .failure(.cancelled) }
            let cpu = performRecognition(scaled, cpuOnly: true)
            if case .success(let lines) = cpu, !lines.isEmpty { outcome = cpu }
            else if case .failure = outcome { outcome = cpu }
        }
        let recognized: [String]
        switch outcome {
        case .success(let lines): recognized = lines
        case .failure(let failure): return .failure(failure)
        }

        if cancel?() == true { return .failure(.cancelled) }
        let lines = recognized
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .failure(.empty) : .success(text)
    }

    public static func recognizeText(
        in imageData: Data,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        try? convert(imageData, cancel: cancel).get().markdown
    }

    static func convert(_ data: Data, cancel: (() -> Bool)?) -> Result<ImportResult, ImportFailure> {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxBitmapLongSide),
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return .failure(.corrupt)
        }
        return recognize(bitmap, cancel: cancel).map { ImportResult(markdown: $0) }
    }

    public static func recognizePDFPage(
        _ page: NSObject,
        cancel: (() -> Bool)? = nil
    ) -> String? {
        guard let pdfPage = page as? PDFKit.PDFPage else { return nil }
        return try? recognizePage(pdfPage, cancel: cancel).get()
    }

    static func recognizePage(_ pdfPage: PDFPage, cancel: (() -> Bool)?) -> Result<String, ImportFailure> {
        let bounds = pdfPage.bounds(for: .mediaBox)
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return .failure(.recognitionFailed) }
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
        ) else { return .failure(.recognitionFailed) }

        context.setFillColor(CGColor.white)
        context.fill(CGRect(origin: .zero, size: size))
        context.scaleBy(x: scale, y: scale)
        pdfPage.draw(with: .mediaBox, to: context)

        guard let cgImage = context.makeImage() else { return .failure(.recognitionFailed) }
        return recognize(cgImage, cancel: cancel)
    }

    // TODO: RecognizeDocumentsRequest for macOS 26+ — check at build time whether the SDK
    // includes this API. If available, add behind #available(macOS 26, *) for structured
    // recognition (paragraphs, lists, tables).

    /// The recognized lines, or the failure Vision reported.
    private static func performRecognition(_ image: CGImage, cpuOnly: Bool) -> Result<[String], ImportFailure> {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if cpuOnly, #available(macOS 15.0, *) {
            // usesCPUOnly is deprecated and, on macOS 27, ignored; pin every compute stage to the CPU.
            if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true } else { return false } }),
               let stages = try? request.supportedComputeStageDevices {
                for stage in stages.keys { request.setComputeDevice(cpu, for: stage) }
            }
        }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return .failure(.recognitionFailed)
        }
        return .success((request.results ?? []).compactMap { $0.topCandidates(1).first?.string })
    }

    private static func scaleIfNeeded(_ image: CGImage) -> CGImage? {
        let longSide = max(CGFloat(image.width), CGFloat(image.height))
        guard longSide > maxBitmapLongSide else { return image }
        let scale = maxBitmapLongSide / longSide
        let newWidth = max(1, Int(CGFloat(image.width) * scale))
        let newHeight = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        return context.makeImage()
    }
}
