import UIKit

/// Launch-environment hooks for the UI tests (never set in normal use).
enum TestHooks {
    /// `HASHMARK_UITEST_SAMPLE=1`: open a sample document at launch instead of the browser.
    static func sampleDocumentURL() -> URL? {
        guard ProcessInfo.processInfo.environment["HASHMARK_UITEST_SAMPLE"] == "1" else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sample.md")
        try? Data(ReaderSample.markdown.utf8).write(to: url)
        return url
    }

    /// `HASHMARK_UITEST_APPEARANCE=dark|light`.
    static var interfaceStyle: UIUserInterfaceStyle? {
        switch ProcessInfo.processInfo.environment["HASHMARK_UITEST_APPEARANCE"] {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
}

/// A document with every kind of content the reader draws.
enum ReaderSample {
    static let markdown = #"""
    # Tidepool

    A small library for reading tide tables. This sample shows what the reader draws.

    ## Install

    1. Add the package.
    2. Import `Tidepool`.

    - [x] Tables
    - [ ] Charts

    ## Tides

    | Time | Height |
    | --- | ---: |
    | 06:12 | 1.8 m |
    | 12:40 | 0.3 m |

    ```swift
    let tide = Tide(height: 1.8)
    print(tide.height)
    ```

    ## Maths

    The range is $h_{max} - h_{min}$, and

    $$
    h(t) = A \cos\left(\frac{2\pi t}{T}\right)
    $$

    ## Flow

    ```mermaid
    graph LR
      Read --> Parse --> Draw
    ```

    > [!TIP]
    > Pull to refresh the table.

    ### Links

    See the [project page](https://example.com/tidepool).
    """#
}
