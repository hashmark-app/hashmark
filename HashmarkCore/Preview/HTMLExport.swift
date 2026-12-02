import Foundation

/// File ▸ Export as HTML: a standalone page with the preview's stylesheet and math fonts inside
/// it, scripts forbidden. Shared by the app, `hashmark html --export` and the MCP `export_html` tool.
public enum HTMLExport {
    public static func page(body: String, title: String, themeCSS: String = "") -> String {
        PreviewTemplate.html(allowRemoteImages: true, body: body, title: title, forExport: true, themeCSS: themeCSS)
    }

    /// The exported page of a whole Markdown document.
    public static func page(markdown: String, title: String, themeCSS: String = "") -> String {
        page(body: MarkdownRenderer.renderSafely(markdown).html, title: title, themeCSS: themeCSS)
    }
}
