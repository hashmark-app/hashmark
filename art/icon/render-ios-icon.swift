import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
// The iOS app icon: swift art/icon/render-ios-icon.swift HashmarkiOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png
// hashmark-icon.svg's tile: paper gradient, full bleed, and the Mac tile's
// four bars scaled by 1024/824 about the centre. Opaque, sRGB, 1024 x 1024.
let side = 1024, scale = 1024.0 / 824.0
let bars: [[(Double, Double)]] = [
    [(452.66, 275.20), (522.22, 262.00), (394.03, 736.80), (324.46, 750.00)],
    [(628.66, 275.20), (698.22, 262.00), (570.03, 736.80), (500.46, 750.00)],
    [(326.71, 415.73), (744.71, 415.73), (739.45, 435.23), (321.45, 435.23)],
    [(284.55, 571.89), (702.55, 571.89), (697.29, 591.39), (279.29, 591.39)],
]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// SVG coordinates: y down.
ctx.translateBy(x: 0, y: Double(side)); ctx.scaleBy(x: 1, y: -1)
let gradient = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
    CGColor(srgbRed: 0xF1 / 255.0, green: 0xF3 / 255.0, blue: 0xF7 / 255.0, alpha: 1)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.setFillColor(CGColor(srgbRed: 0x13 / 255.0, green: 0x28 / 255.0, blue: 0x4B / 255.0, alpha: 1))
for bar in bars {
    let points = bar.map { CGPoint(x: 512 + ($0.0 - 512) * scale, y: 512 + ($0.1 - 512) * scale) }
    ctx.addLines(between: points); ctx.closePath()
}
ctx.fillPath()
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(out))
