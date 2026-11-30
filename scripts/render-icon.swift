import AppKit
// Rasterizes the Hashmark SVG masters into the AppIcon asset catalog (or a preview folder).
// Usage: swift scripts/render-icon.swift art/icon <output.appiconset>
// Pixel-snapped masters: 16 px uses hashmark-icon-16.svg; 32 and 64 px use hashmark-icon-32.svg
// (at 1x and 2x); everything larger uses the main master.
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let out = URL(fileURLWithPath: CommandLine.arguments[2])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let master = NSImage(contentsOf: source.appendingPathComponent("hashmark-icon.svg"))!
let small16 = NSImage(contentsOf: source.appendingPathComponent("hashmark-icon-16.svg"))!
let small32 = NSImage(contentsOf: source.appendingPathComponent("hashmark-icon-32.svg"))!
let sizes: [(Int, Int)] = [(16,1),(16,2),(32,1),(32,2),(128,1),(128,2),(256,1),(256,2),(512,1),(512,2)]
var images: [[String: String]] = []
for (size, scale) in sizes {
    let px = size * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    // macOS's SVG renderer ignores SVG filters, so the drop shadow (Apple's icon grid
    // shadow: 10 pt down, ~12 pt blur) is drawn natively from the tile's silhouette.
    let unit = CGFloat(px) / 1024
    if px >= 128 {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowOffset = NSSize(width: 0, height: -10 * unit)
        shadow.shadowBlurRadius = 24 * unit
        shadow.set()
    }
    let art = px <= 16 ? small16 : (px <= 64 ? small32 : master)
    context.imageInterpolation = px <= 64 ? .none : .high
    art.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
}
let json: [String: Any] = ["images": images, "info": ["version": 1, "author": "xcode"]]
try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]).write(to: out.appendingPathComponent("Contents.json"))
