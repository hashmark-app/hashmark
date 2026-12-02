import AppIntents
import AppKit
import HashmarkCore

/// Shortcuts actions. Each one calls HashmarkCore; none of them reimplements rendering or counting.
/// Titles are catalog keys (English here; the other languages are added on the localization branch).

struct RenderMarkdownIntent: AppIntent {
    static var title: LocalizedStringResource = "Render Markdown to HTML"
    static var description = IntentDescription("Renders Markdown to a sanitized HTML fragment.")
    static var openAppWhenRun = false

    @Parameter(title: "Markdown")
    var markdown: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let html = DocumentIndex.htmlFragment(markdown)
        return .result(value: html)
    }
}

struct GetOutlineIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Outline"
    static var description = IntentDescription("Lists the headings of a Markdown document, one per line.")
    static var openAppWhenRun = false

    @Parameter(title: "Markdown")
    var markdown: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let lines = DocumentIndex.outline(markdown).map { heading in
            String(repeating: "  ", count: max(0, heading.level - 1)) + heading.title
        }
        return .result(value: lines.joined(separator: "\n"))
    }
}

struct GetWordCountIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Word Count"
    static var description = IntentDescription("Counts words the way the Hashmark status bar does.")
    static var openAppWhenRun = false

    @Parameter(title: "Markdown")
    var markdown: String

    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: DocumentIndex.statistics(markdown).words)
    }
}

struct OpenInHashmarkIntent: AppIntent {
    static var title: LocalizedStringResource = "Open in Hashmark"
    static var description = IntentDescription("Opens a file or folder in Hashmark.")
    static var openAppWhenRun = true

    @Parameter(title: "File to open", supportedTypeIdentifiers: ["public.item"])
    var file: IntentFile

    func perform() async throws -> some IntentResult {
        // A file Shortcuts passes as data only (no location on disk) can't be opened in place.
        guard let url = file.fileURL else { throw OpenInHashmarkError.notAFile }
        // Shortcuts hands over a security-scoped URL. Remember it so a later Open Recent works.
        SandboxAccess.remember(url)
        try await Self.open(url)
        return .result()
    }

    /// Opens `url` and reports a failure to Shortcuts rather than in a sheet nobody asked for.
    @MainActor
    static func open(_ url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }
}

enum OpenInHashmarkError: Error, CustomLocalizedStringResourceConvertible {
    case notAFile

    var localizedStringResource: LocalizedStringResource {
        "Hashmark can only open a file that is on disk."
    }
}

struct HashmarkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RenderMarkdownIntent(), phrases: ["Render Markdown in \(.applicationName)"], shortTitle: "Render HTML", systemImageName: "doc.richtext")
        AppShortcut(intent: GetOutlineIntent(), phrases: ["Get the outline in \(.applicationName)"], shortTitle: "Get Outline", systemImageName: "list.bullet")
        AppShortcut(intent: GetWordCountIntent(), phrases: ["Count words in \(.applicationName)"], shortTitle: "Word Count", systemImageName: "textformat.123")
        AppShortcut(intent: OpenInHashmarkIntent(), phrases: ["Open in \(.applicationName)"], shortTitle: "Open in Hashmark", systemImageName: "arrow.up.doc")
    }
}
