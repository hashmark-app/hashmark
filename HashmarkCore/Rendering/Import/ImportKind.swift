import Foundation
import UniformTypeIdentifiers

public enum ImportKind: String, Sendable, CaseIterable {
    case pdf
    case docx
    case doc
    case epub
    case rtf
    case rtfd
    case html
    case webArchive
    case image

    public static func kind(of url: URL) -> ImportKind? {
        if let utType = UTType(filenameExtension: url.pathExtension) {
            return kind(for: utType)
        }
        return kindByExtension(url.pathExtension.lowercased())
    }

    public static func kind(for utType: UTType) -> ImportKind? {
        if utType.conforms(to: .pdf) { return .pdf }
        if utType.identifier == "org.openxmlformats.wordprocessingml.document"
            || utType.identifier == "com.microsoft.word.openxml.document" { return .docx }
        if utType.conforms(to: UTType("com.microsoft.word.doc") ?? .data) { return .doc }
        if utType.identifier == "org.idpf.epub-container" || utType.conforms(to: UTType("org.idpf.epub-container") ?? .data) { return .epub }
        if utType.conforms(to: .rtfd) { return .rtfd }
        if utType.conforms(to: .rtf) { return .rtf }
        if utType.conforms(to: .webArchive) { return .webArchive }
        if utType.conforms(to: .html) { return .html }
        if utType.conforms(to: .image) { return .image }
        if utType.identifier == "com.apple.iwork.pages.sffpages"
            || utType.identifier == "com.apple.iwork.pages.pages" { return nil }
        return nil
    }

    private static func kindByExtension(_ ext: String) -> ImportKind? {
        switch ext {
        case "pdf": return .pdf
        case "docx": return .docx
        case "doc": return .doc
        case "epub": return .epub
        case "rtf": return .rtf
        case "rtfd": return .rtfd
        case "html", "htm", "xhtml": return .html
        case "webarchive": return .webArchive
        case "pages": return nil
        default:
            if MediaTypes.image.contains(ext) { return .image }
            return nil
        }
    }

    public static func isPages(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "pages" { return true }
        if let utType = UTType(filenameExtension: ext) {
            return utType.identifier == "com.apple.iwork.pages.sffpages"
                || utType.identifier == "com.apple.iwork.pages.pages"
        }
        return false
    }
}
