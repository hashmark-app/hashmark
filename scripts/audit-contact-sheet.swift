// Contact sheet of an audit run's scroll frames (docs/perf-audit.md).
//   swift scripts/audit-contact-sheet.swift <audit dir> <pass> <out.png> [title]
// Lays out the frames of the pass: editor above preview, labelled with the time since
// the window appeared, unstyled editor text on screen, and whether the preview was blank.
import AppKit

let args = CommandLine.arguments
guard args.count >= 4 else { print("usage: audit-contact-sheet.swift <dir> <pass> <out.png> [title]"); exit(2) }
let dir = URL(fileURLWithPath: args[1]), pass = args[2], out = URL(fileURLWithPath: args[3])
let title = args.count > 4 ? args[4] : pass
let results = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("results.json"))) as! [String: Any]
let frames = (results["frames"] as! [[String: Any]]).filter { $0["pass"] as? String == pass }
let windowMs = results["windowVisibleAtMs"] as? Double ?? 0
// Every other frame of a long pass; every frame of a short one (the jumps).
let chosen = frames.count <= 8 ? frames : frames.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)

let cellW: CGFloat = 300, editorH: CGFloat = 190, previewH: CGFloat = 190, labelH: CGFloat = 42, pad: CGFloat = 10
let columns = 6
let rows = Int(ceil(Double(chosen.count) / Double(columns)))
let cellH = editorH + previewH + labelH
let size = NSSize(width: CGFloat(columns) * (cellW + pad) + pad, height: CGFloat(rows) * (cellH + pad) + pad + 36)
let image = NSImage(size: size)
image.lockFocus()
NSColor(white: 0.93, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()
let titleAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 16), .foregroundColor: NSColor.black]
(title as NSString).draw(at: NSPoint(x: pad, y: size.height - 28), withAttributes: titleAttrs)
let labelAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.black]
let warnAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.systemRed]

func draw(_ file: String, in rect: NSRect) {
    NSColor.white.setFill(); rect.fill()
    guard let img = NSImage(contentsOf: dir.appendingPathComponent(file)) else {
        ("(no image)" as NSString).draw(at: NSPoint(x: rect.minX + 6, y: rect.midY), withAttributes: warnAttrs); return
    }
    // Top-left part of the snapshot, scaled to the cell width.
    let scale = rect.width / img.size.width
    let srcH = min(img.size.height, rect.height / scale)
    img.draw(in: rect, from: NSRect(x: 0, y: img.size.height - srcH, width: img.size.width, height: srcH), operation: .copy, fraction: 1)
    NSColor(white: 0.6, alpha: 1).setStroke(); NSBezierPath(rect: rect).stroke()
}

for (i, f) in chosen.enumerated() {
    let col = i % columns, row = i / columns
    let x = pad + CGFloat(col) * (cellW + pad)
    let top = size.height - 36 - pad - CGFloat(row) * (cellH + pad)
    let index = f["index"] as? Int ?? 0
    draw(String(format: "%@-%02d-editor.png", pass, index), in: NSRect(x: x, y: top - editorH, width: cellW, height: editorH))
    draw(String(format: "%@-%02d-preview.png", pass, index), in: NSRect(x: x, y: top - editorH - previewH, width: cellW, height: previewH))
    let ms = (f["ms"] as? Double ?? 0) - windowMs
    let unstyled = f["editorUnstyledVisibleChars"] as? Int
    let blank = f["preview.blankViewport"] as? Bool
    // What the status bar showed, when the run recorded it.
    let words = f["wordCountText"] as? String ?? "\(f["wordCountLabel"] as? Int ?? -1) words"
    let line1 = String(format: "t=%.1fs  scroll %.0f%%  ", ms / 1000, (f["fraction"] as? Double ?? 0) * 100) + words
    var line2 = unstyled.map { $0 > 0 ? "UNSTYLED editor text: \($0) chars" : "editor styled" } ?? "editor: n/a"
    line2 += blank == true ? "  BLANK preview" : (blank == nil ? "  no preview" : "")
    (line1 as NSString).draw(at: NSPoint(x: x + 2, y: top - cellH + 24), withAttributes: labelAttrs)
    (line2 as NSString).draw(at: NSPoint(x: x + 2, y: top - cellH + 10),
                             withAttributes: (unstyled ?? 0) > 0 || blank == true ? warnAttrs : labelAttrs)
}
image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
if out.pathExtension.lowercased() == "jpg" {
    try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6])!.write(to: out)
} else {
    try rep.representation(using: .png, properties: [:])!.write(to: out)
}
print("wrote \(out.path) (\(chosen.count) frames)")
