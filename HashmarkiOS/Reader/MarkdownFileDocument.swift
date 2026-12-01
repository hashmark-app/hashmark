import HashmarkCore
import UIKit

/// A Markdown file, read-only: any encoding the Mac app reads (UTF-8 with or without a BOM,
/// UTF-16, Latin-1…). The reader never writes it.
final class MarkdownFileDocument: UIDocument {
    private(set) var text = ""

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data else { throw CocoaError(.fileReadCorruptFile) }
        text = try TextDecoding.decode(data)
    }

    override func contents(forType typeName: String) throws -> Any {
        throw CocoaError(.fileWriteNoPermission) // a reader: never saved
    }
}
