// render-terminal.swift <ansi output> <out.png> <light|dark> [columns]
//
// Draws a command's real terminal output (ANSI styles, 256 colours, OSC 8 links) as Terminal
// shows it, at Retina scale (2x), with Terminal's Basic (light) or Pro (dark) colours: the
// terminal's content area only. Used for docs/site-shots (see its README).
import AppKit

let args = CommandLine.arguments
guard args.count >= 4 else { print("usage: render-terminal <in> <out.png> <light|dark> [columns]"); exit(64) }
let text = try String(contentsOfFile: args[1], encoding: .utf8)
let dark = args[3] == "dark"
let columns = args.count > 4 ? Int(args[4]) ?? 84 : 84

let fontSize: CGFloat = 13, lineHeight: CGFloat = 17, pad: CGFloat = 18
let regular = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
let bold = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
let cell = ("M" as NSString).size(withAttributes: [.font: regular]).width

func rgb(_ r: Int, _ g: Int, _ b: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
}
// Terminal's Basic and Pro profiles.
let background = dark ? rgb(0, 0, 0) : rgb(255, 255, 255)
let foreground = dark ? rgb(242, 242, 242) : rgb(0, 0, 0)
let ansi16: [NSColor] = dark
    ? [rgb(0, 0, 0), rgb(153, 0, 0), rgb(0, 166, 0), rgb(153, 153, 0), rgb(0, 0, 178), rgb(178, 0, 178), rgb(0, 166, 178), rgb(191, 191, 191),
       rgb(102, 102, 102), rgb(229, 0, 0), rgb(0, 217, 0), rgb(229, 229, 0), rgb(0, 0, 255), rgb(229, 0, 229), rgb(0, 229, 229), rgb(229, 229, 229)]
    : [rgb(0, 0, 0), rgb(153, 0, 0), rgb(0, 166, 0), rgb(153, 153, 0), rgb(0, 0, 178), rgb(178, 0, 178), rgb(0, 166, 178), rgb(191, 191, 191),
       rgb(102, 102, 102), rgb(229, 0, 0), rgb(0, 217, 0), rgb(229, 229, 0), rgb(0, 0, 255), rgb(229, 0, 229), rgb(0, 229, 229), rgb(229, 229, 229)]
func xterm(_ n: Int) -> NSColor {
    if n < 16 { return ansi16[n] }
    if n >= 232 { let v = 8 + (n - 232) * 10; return rgb(v, v, v) }
    let steps = [0, 95, 135, 175, 215, 255], i = n - 16
    return rgb(steps[i / 36], steps[(i / 6) % 6], steps[i % 6])
}

let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast(text.hasSuffix("\n") ? 1 : 0)
let size = NSSize(width: CGFloat(columns) * cell + pad * 2, height: CGFloat(lines.count) * lineHeight + pad * 2)
let scale: CGFloat = 2
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
background.setFill()
NSRect(origin: .zero, size: size).fill()

var y = size.height - pad - lineHeight
for line in lines {
    var x = pad
    var isBold = false, dim = false, italic = false, underline = false, strike = false, color: NSColor?, link = false
    var i = line.startIndex
    while i < line.endIndex {
        let c = line[i]
        if c == "\u{1B}", line.index(after: i) < line.endIndex {
            let next = line.index(after: i)
            if line[next] == "[" {
                var j = line.index(after: next), params = ""
                while j < line.endIndex, !line[j].isLetter { params.append(line[j]); j = line.index(after: j) }
                let codes = params.split(separator: ";").compactMap { Int($0) }
                if codes.isEmpty { isBold = false; dim = false; italic = false; underline = false; strike = false; color = nil }
                var k = 0
                while k < codes.count {
                    switch codes[k] {
                    case 0: isBold = false; dim = false; italic = false; underline = false; strike = false; color = nil
                    case 1: isBold = true
                    case 2: dim = true
                    case 3: italic = true
                    case 4: underline = true
                    case 9: strike = true
                    case 30...37: color = ansi16[codes[k] - 30]
                    case 38 where k + 2 < codes.count && codes[k + 1] == 5: color = xterm(codes[k + 2]); k += 2
                    default: break
                    }
                    k += 1
                }
                i = j < line.endIndex ? line.index(after: j) : line.endIndex
                continue
            }
            if line[next] == "]" { // OSC 8 ; ; url ST
                var j = line.index(after: next), body = ""
                while j < line.endIndex, line[j] != "\u{1B}" { body.append(line[j]); j = line.index(after: j) }
                link = body != "8;;"
                i = line.index(j, offsetBy: 2, limitedBy: line.endIndex) ?? line.endIndex
                continue
            }
        }
        var font = isBold ? bold : regular
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        var ink = color ?? foreground
        if dim { ink = ink.blended(withFraction: 0.45, of: background) ?? ink }
        (String(c) as NSString).draw(at: NSPoint(x: x, y: y + 2), withAttributes: [.font: font, .foregroundColor: ink])
        // Underline and strikethrough fill the whole cell, spaces included, as Terminal draws them.
        ink.setFill()
        if underline || link { NSRect(x: x, y: y + 2, width: cell, height: 1).fill() }
        if strike { NSRect(x: x, y: y + lineHeight * 0.45, width: cell, height: 1).fill() }
        x += cell
        i = line.index(after: i)
    }
    y -= lineHeight
}
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print("\(args[2]): \(bitmap.pixelsWide)x\(bitmap.pixelsHigh)")
