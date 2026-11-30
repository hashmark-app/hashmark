import XCTest
@testable import Hashmark
@testable import HashmarkCore

/// XSS / injection vectors rendered through the full markdown pipeline.
final class SanitizerTests: XCTestCase {

    /// Classic and modern XSS payloads (OWASP cheat sheet, mXSS, DOM clobbering, CSS exfiltration…).
    static let payloads: [String] = [
        "<script>alert(1)</script>",
        "<SCRIPT SRC=//evil.example/x.js></SCRIPT>",
        "<script\n>alert(1)</script\n>",
        "<img src=x onerror=alert(1)>",
        "<img src=\"x\" onerror=\"alert(1)\"/>",
        "<IMG SRC=\"javascript:alert('XSS');\">",
        "<img src=jav&#x09;ascript:alert(1)>",
        "<img src=\"jav\tascript:alert(1)\">",
        "<img src=\" &#14;  javascript:alert(1)\">",
        "<img srcset=\"https://evil.example/a.png 1x\">",
        "<img src=\"data:image/svg+xml;base64,PHN2Zz48c2NyaXB0PmFsZXJ0KDEpPC9zY3JpcHQ+PC9zdmc+\">",
        "<svg onload=alert(1)>",
        "<svg><script>alert(1)</script></svg>",
        "<math><mtext><table><mglyph><style><img src=x onerror=alert(1)>",
        "<svg></p><style><a id=\"</style><img src=1 onerror=alert(1)>\">",
        "<noscript><p title=\"</noscript><img src=x onerror=alert(1)>\"></noscript>",
        "<iframe src=\"javascript:alert(1)\"></iframe>",
        "<iframe srcdoc=\"<script>alert(1)</script>\"></iframe>",
        "<object data=\"javascript:alert(1)\"></object>",
        "<embed src=\"javascript:alert(1)\">",
        "<a href=\"javascript:alert(1)\">x</a>",
        "<a href=\"JaVaScRiPt:alert(1)\">x</a>",
        "<a href=\"&#106;&#97;&#118;&#97;&#115;&#99;&#114;&#105;&#112;&#116;&#58;alert(1)\">x</a>",
        "<a href=\"java\nscript:alert(1)\">x</a>",
        "<a href=\"vbscript:msgbox(1)\">x</a>",
        "<a href=\"data:text/html,<script>alert(1)</script>\">x</a>",
        "<a href=\"file:///etc/passwd\">x</a>",
        "<a href=\"md-preview://local/etc/passwd\">x</a>",
        "<a href=\"https://ok.example\" onclick=\"alert(1)\" ping=\"https://evil.example\" target=\"_blank\">x</a>",
        "[x](javascript:alert(1))",
        "[x](JAVASCRIPT:alert(1))",
        "[x](data:text/html;base64,PHNjcmlwdD5hbGVydCgxKTwvc2NyaXB0Pg==)",
        "![x](javascript:alert(1))",
        "<javascript:alert(1)>",
        "<form action=\"https://evil.example\"><input name=q><button>go</button></form>",
        "<input type=image src=https://evil.example/a.png>",
        "<input type=text autofocus onfocus=alert(1)>",
        "<button formaction=\"javascript:alert(1)\">x</button>",
        "<meta http-equiv=\"refresh\" content=\"0;url=https://evil.example\">",
        "<base href=\"https://evil.example/\">",
        "<link rel=stylesheet href=https://evil.example/x.css>",
        "<link rel=prefetch href=https://evil.example/>",
        "<style>@import 'https://evil.example/x.css'; body{background:url(https://evil.example/)}</style>",
        "<div style=\"background:url(https://evil.example/bg.png)\">x</div>",
        "<p style=\"color:red\">x</p>",
        "<table background=\"https://evil.example/bg.png\"><tr><td>x</td></tr></table>",
        "<body onload=alert(1)>",
        "<details open ontoggle=alert(1)>",
        "<video poster=https://evil.example/p.png><source src=https://evil.example/v.mp4></video>",
        "<audio src=https://evil.example/a.mp3 autoplay></audio>",
        "<template><script>alert(1)</script></template>",
        "<textarea><script>alert(1)</script></textarea>",
        "<title><script>alert(1)</script></title>",
        "<xmp><script>alert(1)</script></xmp>",
        "<plaintext><script>alert(1)</script>",
        "<!--<img src=x onerror=alert(1)>-->",
        "<![CDATA[<script>alert(1)</script>]]>",
        "<a id=mdr-content>clobber</a><form name=getElementById></form>",
        "<img name=getElementById src=x>",
        "<div data-task-line=\"1\" data-x=\"y\">x</div>",
        "<a href=\"//evil.example/x\">x</a>",
        "<img src=\"\\\\evil.example\\x.png\">",
        "<isindex action=javascript:alert(1) type=image>",
        "<marquee onstart=alert(1)>x</marquee>",
        "<portal src=https://evil.example></portal>",
        "<a href=\"https://ok.example\" style=\"position:fixed;top:0;left:0;width:100%;height:100%\">overlay</a>",
        "<div id=\"x\" class=\"markdown-body task-list-item-checkbox\">class spoof</div>",
    ]

    private static let forbiddenFragments: [String] = [
        "<script", "</script", "<iframe", "<object", "<embed", "<svg", "<math", "<style", "<link", "<meta",
        "<base", "<form", "<button", "<textarea", "<audio", "poster", "autoplay", "<source", "<template", "<noscript",
        "<xmp", "<plaintext", "<portal", "<isindex", "<marquee", "<body", "<title",
        "javascript:", "vbscript:", "data:text", "srcset", "ping=", "style=", "background=", "formaction",
        "onerror", "onload", "onclick", "onfocus", "ontoggle", "onstart", "target=", "data-x",
    ]

    /// URL schemes that must never appear in an emitted attribute value.
    private static let forbiddenURLFragments = ["javascript:", "vbscript:", "data:text", "data:image/svg", "file:", "md-preview:"]

    func testPayloadsAreNeutralized() {
        for payload in Self.payloads {
            for wrapped in [payload, "text " + payload + " text", "- item " + payload, "> " + payload] {
                let html = MarkdownRenderer.render(wrapped).html
                let lower = html.lowercased()
                for fragment in Self.forbiddenFragments {
                    // Text content may legitimately mention these words, but only escaped,
                    // i.e. never as a tag (`<x`) or an attribute (`x=`). Check what the
                    // browser would actually see by stripping escaped text out first.
                    let markupOnly = Self.markupOnly(lower)
                    XCTAssertFalse(markupOnly.contains(fragment),
                                   "Payload \(payload.debugDescription) produced \(fragment.debugDescription) in markup:\n\(html)")
                }
                XCTAssertFalse(lower.contains("id=\"mdr-"), "Reserved id leaked: \(html)")
                for attr in Self.urlAttributes(lower) {
                    for fragment in Self.forbiddenURLFragments {
                        XCTAssertFalse(attr.contains(fragment), "Payload \(payload.debugDescription) produced URL \(attr):\n\(html)")
                    }
                }
            }
        }
    }

    func testProtocolRelativeLinkIsPinnedToHTTPS() {
        let html = MarkdownRenderer.render("<a href=\"//evil.example/x\">x</a>").html
        XCTAssertTrue(html.contains(#"href="https://evil.example/x""#), html)
    }

    func testNoUnescapedAngleBracketsInAttributes() {
        let html = MarkdownRenderer.render("<a title='\"><img src=x onerror=alert(1)>' href=\"https://ok.example\">x</a>").html
        XCTAssertFalse(html.contains("<img"), html)
        XCTAssertTrue(html.contains("&quot;&gt;&lt;img"), html)
    }

    func testURLSanitizer() {
        typealias S = HTMLSanitizer
        XCTAssertEqual(S.sanitizeURL("https://a.example/x", for: .link), "https://a.example/x")
        XCTAssertEqual(S.sanitizeURL("mailto:a@b.example", for: .link), "mailto:a@b.example")
        XCTAssertEqual(S.sanitizeURL("#section", for: .link), "#section")
        XCTAssertEqual(S.sanitizeURL("docs/other.md", for: .link), "docs/other.md")
        XCTAssertEqual(S.sanitizeURL("../img/a.png", for: .image), "../img/a.png")
        XCTAssertEqual(S.sanitizeURL("  https://a.example  ", for: .link), "https://a.example")
        XCTAssertEqual(S.sanitizeURL("data:image/png;base64,iVBORw0KGgo=", for: .image), "data:image/png;base64,iVBORw0KGgo=")
        XCTAssertNil(S.sanitizeURL("data:image/png;base64,iVBORw0KGgo=", for: .link))
        XCTAssertNil(S.sanitizeURL("data:image/svg+xml;base64,AAAA", for: .image))
        XCTAssertNil(S.sanitizeURL("javascript:alert(1)", for: .link))
        XCTAssertNil(S.sanitizeURL("\u{0}javascript:alert(1)", for: .link))
        XCTAssertNil(S.sanitizeURL("java\tscript:alert(1)", for: .link))
        XCTAssertNil(S.sanitizeURL("java\u{0B}script:alert(1)", for: .link))
        XCTAssertNil(S.sanitizeURL("file:///etc/passwd", for: .image))
        XCTAssertNil(S.sanitizeURL("ftp://x.example/", for: .link))
        XCTAssertNil(S.sanitizeURL("md-preview://local/etc/hosts", for: .image))
        XCTAssertEqual(S.sanitizeURL("\\\\evil.example/a.png", for: .image), "https://evil.example/a.png")
        // A colon after a slash is not a scheme.
        XCTAssertEqual(S.sanitizeURL("a/b:c", for: .link), "a/b:c")
    }

    func testEscaping() {
        XCTAssertEqual(HTMLSanitizer.escapeText("<a&b>"), "&lt;a&amp;b&gt;")
        XCTAssertEqual(HTMLSanitizer.escapeAttribute("\"'`<>&"), "&quot;&#39;&#96;&lt;&gt;&amp;")
    }

    /// Values of href/src attributes in the output.
    private static func urlAttributes(_ html: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\s(?:href|src)="([^"]*)""#)
        return regex.matches(in: html, range: NSRange(location: 0, length: (html as NSString).length)).map {
            (html as NSString).substring(with: $0.range(at: 1))
        }
    }

    /// Removes text content so assertions only see tags and attributes.
    private static func markupOnly(_ html: String) -> String {
        // The sanitizer always double-quotes attribute values and escapes `<>"` inside
        // them, so quoted values are inert data: drop them too.
        var result = ""
        var inTag = false, inValue = false
        for ch in html {
            if inTag && ch == "\"" { inValue.toggle(); continue }
            if inValue { continue }
            if ch == "<" { inTag = true }
            if inTag { result.append(ch) }
            if ch == ">" { inTag = false; result.append(" ") }
        }
        return result
    }
}
