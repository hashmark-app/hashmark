import Foundation
import HashmarkCore

private let maxBytes = 2 * 1024 * 1024

@_cdecl("HashmarkImportMarkdown")
public func HashmarkImportMarkdown(attributes: NSMutableDictionary,
                                   contentTypeUTI: CFString,
                                   pathToFile: CFString) -> Bool {
    let path = Unmanaged<CFString>.fromOpaque(Unmanaged.passUnretained(pathToFile).toOpaque())
        .takeUnretainedValue() as String
    let url = URL(fileURLWithPath: path)

    guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: maxBytes), !data.isEmpty else { return false }

    guard let markdown = try? TextDecoding.decode(data) else { return false }
    let metadata = SpotlightMetadata(markdown: markdown, fileURL: url)
    let dict = metadata.importerAttributes

    let mutable = Unmanaged<NSMutableDictionary>.fromOpaque(
        Unmanaged.passUnretained(attributes).toOpaque()
    ).takeUnretainedValue()
    for (key, value) in dict {
        mutable[key] = value
    }
    return true
}
