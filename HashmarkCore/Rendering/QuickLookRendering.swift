import AppKit
import UniformTypeIdentifiers

/// HTML for the Finder Quick Look preview (space bar on a .md file).
///
/// Same renderer, sanitizer and stylesheet as the app; the page's CSP only allows
/// images that are attached to the preview (`cid:`) or inline `data:` images, so a
/// Quick Look preview never touches the network.
public enum QuickLookHTML {
    public struct Attachment {
        public let data: Data
        public let contentType: UTType
    }

    public static let maxAttachments = 50
    public static let maxAttachmentBytes = 20 * 1024 * 1024

    /// - Parameter inlineImages: embed local images as `data:` URLs (thumbnails) instead of `cid:` attachments.
    public static func build(markdown: String, title: String, directory: URL?,
                      showFrontMatter: Bool = false, fileURL: URL? = nil,
                      inlineImages: Bool = false) -> (html: String, attachments: [String: Attachment]) {
        var body = MarkdownRenderer.render(markdown, options: RenderOptions(showFrontMatter: showFrontMatter),
                                           fileURL: fileURL).html
        var attachments: [String: Attachment] = [:]
        if let directory {
            body = attachImages(in: body, directory: directory, attachments: &attachments, inline: inlineImages)
        }
        let html = PreviewTemplate.html(allowRemoteImages: false, body: body, title: title, quickLook: true)
        return (html, attachments)
    }

    /// What the Finder extension returns for a file. `PreviewProvider.providePreview` makes exactly this
    /// call, so tests drive the same path: read the file, decode it, render with Show Front Matter.
    public static func preview(forFileAt url: URL, settings: SharedSettings = .shared) throws
        -> (title: String, html: String, attachments: [String: Attachment]) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let markdown = try TextDecoding.decode(data)
        let (html, attachments) = build(markdown: markdown, title: url.lastPathComponent,
                                        directory: url.deletingLastPathComponent(),
                                        showFrontMatter: settings.showFrontMatter, fileURL: url)
        return (url.lastPathComponent, html, attachments)
    }

    private static let imageSource = try! NSRegularExpression(pattern: #"(<img\b[^>]*?\ssrc=")([^"]*)(")"#)

    /// Relative images next to the document become attachments referenced as `cid:`.
    public static func attachImages(in html: String, directory: URL, attachments: inout [String: Attachment], inline: Bool = false) -> String {
        let ns = html as NSString
        var result = ""
        var last = 0
        for match in imageSource.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let src = ns.substring(with: match.range(at: 2))
                .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            guard attachments.count < maxAttachments, HTMLSanitizer.scheme(of: src) == nil, !src.hasPrefix("/"),
                  let decoded = src.split(separator: "?").first.map(String.init)?.removingPercentEncoding else { continue }
            let file = directory.appendingPathComponent(decoded).standardizedFileURL.resolvingSymlinksInPath()
            guard MediaTypes.image.contains(file.pathExtension.lowercased()),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxAttachmentBytes,
                  let data = try? Data(contentsOf: file) else { continue }
            let id = "img\(attachments.count)"
            let type = UTType(filenameExtension: file.pathExtension) ?? .image
            attachments[id] = Attachment(data: data, contentType: type)
            result += ns.substring(with: NSRange(location: last, length: match.range(at: 2).location - last))
            if inline {
                // Only raster types the sanitizer would also accept as data: URLs (never SVG).
                guard let mime = type.preferredMIMEType, ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) else {
                    result += ns.substring(with: match.range(at: 2))
                    last = NSMaxRange(match.range(at: 2))
                    continue
                }
                result += "data:\(mime);base64," + data.base64EncodedString()
            } else {
                result += "cid:" + id
            }
            last = NSMaxRange(match.range(at: 2))
        }
        result += ns.substring(from: last)
        return result
    }
}

/// Finder thumbnails: the start of the document drawn as a page.
public enum MarkdownThumbnail {
    /// A plain, styled rendition of the first lines (no network, no HTML engine).
    public static func attributedText(for markdown: String, scale: CGFloat = 1, maxLines: Int = 60) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = NSFont.systemFont(ofSize: 11 * scale)
        let mono = NSFont.monospacedSystemFont(ofSize: 9.5 * scale, weight: .regular)
        let ink = NSColor(srgbRed: 0.12, green: 0.14, blue: 0.16, alpha: 1)
        let muted = NSColor(srgbRed: 0.40, green: 0.43, blue: 0.47, alpha: 1)
        var inFence = false
        var lines = markdown.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            lines.removeSubrange(0...end)
        }
        for raw in lines.prefix(maxLines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { inFence.toggle(); continue }
            var text = line
            var attributes: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: ink]
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = 3 * scale
            if inFence {
                text = raw
                attributes = [.font: mono, .foregroundColor: muted]
            } else if let hashes = line.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
                let level = line[hashes].filter { $0 == "#" }.count
                text = String(line[hashes.upperBound...])
                let size = [22, 17, 14, 12.5, 11.5, 11][level - 1] * scale
                attributes[.font] = NSFont.systemFont(ofSize: size, weight: .bold)
                paragraph.paragraphSpacingBefore = 4 * scale
            } else if let task = line.range(of: #"^[-+*]\s+\[([ xX])\]\s+"#, options: .regularExpression) {
                text = (line[task].lowercased().contains("x") ? "☑︎ " : "☐ ") + line[task.upperBound...]
            } else if let bullet = line.range(of: #"^[-+*]\s+"#, options: .regularExpression) {
                text = "•  " + line[bullet.upperBound...]
            } else if line.hasPrefix(">") {
                text = String(line.drop { $0 == ">" || $0 == " " })
                if let alert = text.range(of: #"^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]"#, options: [.regularExpression, .caseInsensitive]) {
                    let type = text[alert].dropFirst(2).dropLast()
                    text = type.prefix(1).uppercased() + type.dropFirst().lowercased()
                    attributes[.font] = NSFont.systemFont(ofSize: 11 * scale, weight: .semibold)
                }
                attributes[.foregroundColor] = muted
            } else if line.hasPrefix("|") {
                if line.range(of: #"^\|?[\s:|-]+$"#, options: .regularExpression) != nil { continue } // delimiter row
                text = line.trimmingCharacters(in: CharacterSet(charactersIn: "| "))
                    .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "    ")
            } else if line.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil {
                text = "────────"
                attributes[.foregroundColor] = muted
            }
            if !inFence {
                // Drop inline syntax: links keep their text; emphasis and code markers go.
                text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                text = text.replacingOccurrences(of: #"(\*\*|__|\*|_|~~|`)"#, with: "", options: .regularExpression)
                text = Emoji.replaceShortcodes(in: text)
            }
            attributes[.paragraphStyle] = paragraph
            out.append(NSAttributedString(string: text + "\n", attributes: attributes))
        }
        return out
    }

    /// Draws a white page with the document's opening text into the current context.
    public static func draw(_ markdown: String, in rect: NSRect) {
        NSColor.white.setFill()
        rect.fill()
        NSColor(white: 0.82, alpha: 1).setStroke()
        NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5)).stroke()
        let scale = max(rect.width / 280, 0.25)
        let inset = 18 * scale
        attributedText(for: markdown, scale: scale).draw(with: rect.insetBy(dx: inset, dy: inset),
                                                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
