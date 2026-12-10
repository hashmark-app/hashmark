# Hashmark

A native Markdown editor for Mac, a reader for iPhone and iPad, and a `hashmark` command.

[hashmarkmd.com](https://hashmarkmd.com)

<!-- The App Store listing is not live yet. When it is, put its URL in href and uncomment:
<a href="APP_STORE_URL">
  <img src="docs/images/app-store-badge.svg" alt="Download on the App Store" height="40">
</a>
-->

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.webp">
  <img src="docs/images/hero-light.webp" alt="Hashmark in Split view: the Markdown source of a sample README on the left and its live preview on the right, with headings, a bulleted list, a typeset math equation, a Mermaid flowchart and a table." width="100%">
</picture>

## Features

**Mac**
- Write in Editor, Split, Preview, or Live. Live hides Markdown syntax except on the line you are editing.
- GitHub Flavored Markdown: tables, task lists, footnotes, alerts, and emoji. Syntax-highlighted code, LaTeX math, and Mermaid diagrams.
- Paste a screenshot and it is saved next to the document. Paste from a web page, Notes, Pages, or a spreadsheet and get clean Markdown.
- Paste an AI answer with ⌘V, or start a note with **File ▸ New from Clipboard**. **Edit ▸ Copy As** copies rich text or HTML. **Copy for AI** copies the Markdown source and shows its estimated token count.
- **File ▸ Import…** turns PDFs, Word (.docx) files, unprotected EPUBs, rich text, saved web pages, and images into new, unsaved Markdown tabs.
- Edit tables in the preview. Focus mode, typewriter scrolling, word count, reading time, and word goals.
- Vim key bindings and a command palette (⇧⌘P). Outline sidebar, folder browser, and search across files.
- Quick Look and Finder thumbnails for `.md` files. Print, share, or export to PDF or HTML.
- In apps that support macOS Services, select text and choose **Copy as Rich Text**, **Convert to Markdown**, or **New Markdown Note from Selection**. A browser selection can become a note with headings and links.
- Spotlight search of the files you open, and Shortcuts actions (render HTML, outline, word count, open a file).
- Opens untrusted files safely. A document cannot run code, and it loads nothing from the web unless you turn on remote images.

**iPhone and iPad**
- A reader for the same files: tables, code, math, and diagrams, in light and dark, at your text size.
- Open from Files, iCloud Drive, or another app's share sheet. An outline of the headings: a sidebar on iPad, one tap away on iPhone.
- Files shows a rendered thumbnail of each note.
- VoiceOver reads headings with their level, and math as words. Links open in your browser. Images from the web load only if you turn them on.

**Command line** (the full tool comes with the direct download: `brew install --cask hashmark-app/tap/hashmark`, or `Hashmark.dmg` from [GitHub Releases](https://github.com/hashmark-app/hashmark/releases). The App Store app can't include it, since the sandbox rules it out; with that app, a small `hashmark` launcher that opens files is at [hashmarkmd.com/cli](https://hashmarkmd.com/cli). See [Getting the command](docs/cli-json.md#getting-the-command))
- `hashmark file.md` opens a file. `hashmark --json` prints stats, headings, HTML, or a terminal rendering as JSON.
- `hashmark mcp` is a Model Context Protocol server on standard input and output: render, outline, stats, validate, export, and open in Hashmark. It does not use the network. Only the export tools write files: each writes to the path you give it and never replaces an existing file unless the call passes `overwrite: true`. Setup, including this Claude Desktop snippet, is in [docs/cli-json.md](docs/cli-json.md).

```json
{
  "mcpServers": {
    "hashmark": {
      "command": "/usr/local/bin/hashmark",
      "args": ["mcp"]
    }
  }
}
```

## Languages

English, Spanish, French, German, Japanese, Simplified Chinese, Brazilian Portuguese, Korean, and Italian. The name Hashmark is not translated.

## Privacy

No tracking, no account, no analytics. Hashmark makes no network request of its own: images (and video, on the Mac) from the web load only if you turn them on, and links you click open in your browser. A problem report includes only the app version, the system version, and the Mac model, never the document, and nothing is sent until you send it.

## License

[MIT](LICENSE).

## Features in detail

**Views**
- **Editor** (⌘1), **Split** (⌘2, the preview scrolls with the editor), **Preview** (⌘3) and **Live** (⌘4). Live is a single pane where formatting appears as you type: Markdown syntax is hidden except on the line you're editing, and checkboxes, bullets, rules, quote bars and local images are drawn inline. Clicking a checkbox toggles it.
- **Sidebar** (⌃⌘S). The **Outline** tab lists the document's headings: click one to jump to it, drag one to move its whole section, or type to filter. The **Files** tab lists the Markdown files in the document's folder, and its search field searches the names and the text of every file. **File ▸ Open Folder…** (⌥⌘O) opens a folder's README and shows its files.
- **Open Quickly** (⇧⌘O) finds files by name and searches their contents. Opening a text match jumps to that line.
- **Command palette** (⇧⌘P) lists every command available right now, with its shortcut.
- **Status bar** shows the word count and reading time (and progress toward a word goal, set with *View ▸ Set Word Goal…*), Saved or Edited, the cursor position, and the Vim mode.
- **Focus mode** (⇧⌘F) dims everything except the current paragraph. **Typewriter scrolling** (⇧⌘T) keeps the current line centered.
- **Preview themes** (*View ▸ Preview Theme*): GitHub, Academic, Typewriter and Solarized, plus your own `.css` files in the Themes folder.

**Markdown**
- GitHub Flavored Markdown via cmark-gfm: tables, task lists, strikethrough, autolinks, footnotes, heading anchors, and GitHub **alerts** (`> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, `> [!CAUTION]`), **emoji shortcodes** (`:rocket:`), and YAML **front matter** shown as a table.
- **Syntax-highlighted code** (highlight.js, about 40 languages), **math** (`$…$`, `$$…$$` and ` ```math ` blocks, typeset by KaTeX in its own fonts, with MathML kept for VoiceOver), and **Mermaid diagrams** (` ```mermaid `).
- Smart typography in the preview: curly quotes, dashes, ellipses and hanging punctuation, never inside code.
- **Clickable task lists**: checkboxes in the preview toggle `[ ]` and `[x]` in the source, with undo.
- **Tables you can edit in the preview**: click a cell, type, then press Tab or Shift-Tab to move between cells (Tab on the last cell adds a row), Return to finish, or Escape to cancel. The source table is re-aligned, and undo works.
- **Video**: local files (`![](videos/clip.mov)`) always play. Public URLs play when *View ▸ Load Remote Images & Video* is on. Video never autoplays.

**Writing**
- Syntax highlighting, find and replace (⌘F, ⌥⌘F), list continuation, a Format menu, and Vim key bindings (⌃⌘V).
- **Smart paste**:
  - A screenshot is saved as `images/image-….png` next to the document.
  - Image and video files from Finder are copied into `images/` or `videos/`.
  - A URL pasted onto selected text becomes a link.
  - A spreadsheet range becomes a table.
  - Rich text from a web page, Notes, TextEdit or Pages becomes clean Markdown. ⌥⇧⌘V always pastes plain text.
- **Drop** images, videos or CSV files onto the editor or the preview to get image tags or tables. Drop `.md` files onto the editor to get relative links.

**Documents and the system**
- **Live reload**: when another app changes the file (vim, VS Code, git, an AI agent appending to it), the editor and preview update within about 50 ms in Release builds (the budget is 150 ms). The cursor, selection and the text at the top of the view stay put, and the changed blocks glow briefly and fade (no animation with Reduce Motion). This covers in-place writes, appends, atomic saves (write a temporary file, then rename it over the document) and delete + recreate. If you have unsaved edits, a sheet asks whether to keep your version or use the one on disk (undoable). Nothing is overwritten silently.
- NSDocument behavior: autosave, **Browse All Versions…** (a timeline of earlier versions), Revert, Duplicate, Rename, Open Recent and tabs.
- **Print** (⌘P), **Export as PDF** (⇧⌘E) and **Export as HTML**.
- **Quick Look**: press Space on a `.md` file in Finder to see it rendered. Finder thumbnails show the start of the page. On iPhone and iPad, Files shows the same rendered thumbnail for `.md` and `.markdown`.
- **Feedback, on your terms.** *Help ▸ Send Feedback…* (also linked from the About window) opens a pre-filled email to the support address. *Help ▸ Report a Problem…* offers that email, or a new GitHub issue, and attaches the most recent Hashmark crash report only if you tick the box. *Help ▸ Hashmark on GitHub* opens the repository. A report includes only the app version, macOS version and Mac model, never document content, and nothing is ever sent automatically. The support address and repository URL are single constants in `Hashmark/App/Support.swift`.
- On first launch, the app asks once whether it should open `.md` files. It asks for an App Store review only after it has been used on 10 different days.
- Fast: in the running app, a document's window is on screen in about 130 ms and its rendered preview in about 175 ms. `scripts/measure-open.sh` checks this and fails above 200 ms.

## Command line

The full `hashmark` tool comes with the direct download of Hashmark (Developer ID, notarized):

```sh
brew install --cask hashmark-app/tap/hashmark
```

Homebrew links the command for you. From `Hashmark.dmg` on
[GitHub Releases](https://github.com/hashmark-app/hashmark/releases), drag Hashmark to
Applications, then Hashmark ▸ Install Command Line Tool… adds `/usr/local/bin/hashmark` (a link
to the tool inside the app; macOS asks for an administrator password), and Hashmark ▸ Uninstall
Command Line Tool… removes it. The App Store app can't include the tool (see
[Getting the command](docs/cli-json.md#getting-the-command)); with it, install the small
`hashmark` launcher from [hashmarkmd.com/cli](https://hashmarkmd.com/cli), which opens files in
Hashmark.

```sh
hashmark README.md                    # open a file (or several)
hashmark .                            # open a folder: its README, with the Files sidebar
git config --global core.editor "hashmark --wait"   # --wait returns when the window closes
curl -s https://example.com/notes.md | hashmark      # piped input opens as a new document
hashmark cat CHANGELOG.md             # print it rendered for the terminal (plain when piped
                                      # or with NO_COLOR; --color, --width N,
                                      # --front-matter to show YAML front matter)
hashmark --json headings README.md    # outline as JSON (also: stats, html, cat)
hashmark mcp                          # MCP server on stdin/stdout (render, validate, export…)
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/cli-cat-dark.webp">
  <img src="docs/images/cli-cat-light.webp" alt="A terminal running hashmark cat README.md: colored headings, a bordered table, syntax-highlighted Swift code, task-list checkboxes and a labelled Tip callout." width="711">
</picture>

### JSON and MCP

`--json` goes before the subcommand. Success is one JSON object on standard output. Failure is
one JSON object on standard error, and the exit code is unchanged (64 usage, 66 no input,
69 unavailable, 1 other).

```sh
hashmark --json stats README.md
hashmark --json headings README.md
hashmark --json html --page README.md
hashmark --json cat --width 80 README.md
```

`headings` lists level, title, 1-based line, and anchor. `stats` reports `words`, `characters`,
`reading_minutes`, and `words_per_minute` (230, the same count as the status bar). `html` prints
sanitized HTML (a fragment, or a page with `--page`). An error looks like
`{"ok":false,"error":{"code":"needs_input","message":"..."}}`.

`hashmark mcp` is a Model Context Protocol server (stdio). Its tools: `render_markdown`,
`render_html`, `outline`, `stats`, `validate` (broken math, Mermaid that doesn't parse, bad
tables, dead relative links and anchors, each with its line), `export_html` and `export_pdf`
(written only to the path you give, never over a file unless asked), and `open_in_hashmark`.
None uses the network. The JSON objects, error codes and client setup are in
[docs/cli-json.md](docs/cli-json.md).

## Security model for rendered HTML

Markdown can contain raw HTML, so the preview treats every document as hostile. The layers below are independent, and each one alone blocks script execution:

1. **Allowlist sanitizer** (`HTMLSanitizer`). cmark's output is re-parsed with an HTML5 parser (SwiftSoup), and a new document is serialized from an allowlist of tags and attributes, with all text and attribute values re-escaped.
   - Always removed: scripts, event handlers, `style`, forms, iframes, objects, SVG, `meta`, `base`, `link`, `srcset`, `ping`, and URLs other than `http`, `https`, `mailto` or relative.
   - Code highlighting output is only accepted if it is exactly `<span class="hljs-…">` and escaped text.
   - Math is rebuilt from a MathML allowlist, with KaTeX run with `trust: false` and a macro-expansion limit.
2. **JavaScript is disabled** for page content (`allowsContentJavaScript = false`). The app's own small bridge script (checkboxes, table cells, scroll sync) runs in an isolated `WKContentWorld` that document content can't reach. highlight.js and KaTeX run in a separate JavaScriptCore context with no DOM and no network.
3. **Strict Content-Security-Policy**, sent both as a response header and as a `<meta>` tag: no scripts, frames, objects, forms, connections or fonts.
4. **No network by default.** Remote images and video load only when you turn on *View ▸ Load Remote Images & Video*. Even then, no Referer is sent, there are no cookies (non-persistent data store), and DNS prefetch is off.
5. **Diagrams are inert.** Mermaid runs with `securityLevel: "strict"` in a hidden web view that also has page JavaScript disabled (Mermaid runs in its own content world), no network, and no navigation. Its SVG is shown only as an `<img>` data URL, where SVG can't run script, load anything, or affect the page around it.
6. **No navigation.** The preview never navigates. Clicked web links open in your browser, `.md` links open in Hashmark, and other local files are only revealed in Finder.
7. **Restricted file access.** Local images and video go through a private `md-preview:` URL scheme handler. It serves only regular image and video files, checked after resolving symlinks, and streams video in byte ranges.
8. **Resource limits.** Nesting depth is capped before parsing, the sanitizer is iterative (no recursion), rendering runs on a 64 MB-stack background thread, and highlighting and math have size limits.
9. **Quick Look** runs in sandboxed extensions with the same renderer, and its CSP allows only images attached to the preview, so it never touches the network.

Every layer is tested on its own against a real WKWebView, with a local HTTP server that detects any outbound request. This includes injecting **unsanitized** HTML to prove that the CSP and the disabled JavaScript hold without the sanitizer.

## Building

Requires Xcode 15 or later (macOS 14, iOS 17) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46. `project.yml` is the project. Do not edit `project.pbxproj` by hand: `xcodegen generate` rewrites it.

```sh
xcodegen generate
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Release/Hashmark.app
```

The iPhone and iPad reader is the `HashmarkiOS` scheme. The `hashmark` command is built with the Mac app.

`Release` is the App Store app. `Direct` is the direct download: the same app, unsandboxed, with
the `hashmark` command and its MCP server embedded ([docs/sandbox.md](docs/sandbox.md#the-hashmark-command-and-hashmark-mcp)).
`scripts/release-direct.sh` archives it, exports it with Developer ID, makes `Hashmark.dmg`,
signs, notarizes and staples it, checks it with Gatekeeper and prints its SHA-256:

```sh
DEVELOPMENT_TEAM=<team id> ASC_KEY_PATH=<AuthKey.p8> ASC_KEY_ID=<key id> ASC_ISSUER_ID=<issuer id> \
  scripts/release-direct.sh            # --no-notarize stops before notarizing
```

CI (`.github/workflows/ci.yml`) builds and runs the unit tests on every pull request and push to
main; `release.yml` runs the release script for a `v*` tag and publishes the GitHub Release.

### Signing

Builds are ad-hoc signed by default (`Config/Signing.xcconfig`), so no developer account is needed. To sign with your team and turn on the hardened runtime (required for notarization), copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` (git-ignored) and set your team. The hardened runtime is off for ad-hoc builds because library validation only loads the embedded `HashmarkCore.framework` when everything has the same Team ID.

Release builds are stripped (symbols go to the `.dSYM`). The app is about 11 MB, or about 4.4 MB zipped.

## Tests

```sh
# Unit + WebKit integration tests
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -derivedDataPath build/DerivedData -only-testing:HashmarkTests test

# UI tests (real mouse and keyboard; macOS asks you to authorize the test runner the first time)
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -derivedDataPath build/DerivedData -only-testing:HashmarkUITests test

# The same against the Release build, as shipped (Find, light and dark, and Find timing in a 10 MB
# document; TEST_RUNNER_HASHMARK_TRACE_DIR=<dir> keeps the app's trace for the timings;
# TEST_RUNNER_MDR_APPEARANCE=light or dark runs every UI test in that appearance)
xcodebuild -project Hashmark.xcodeproj -scheme HashmarkReleaseUITests -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData test

# Open-time budget (release blocker: a warm open must take under 200 ms)
scripts/measure-open.sh

# Opening documents of any size (release blocker; the bars are listed at the top of the script)
scripts/measure-large.sh

# Export as PDF and Print of a 10 MB document (release blocker: export under 30 s with progress shown)
scripts/measure-export.sh

# Live-reload latency in the Release app (another process writes the file; every reload must take under 150 ms)
scripts/measure-reload.py

# Benchmarks behind docs/benchmarks.md: per-stage timings, parsers, eager vs on-demand script loading
xcodebuild -project Hashmark.xcodeproj -target HashmarkBench -configuration Release SYMROOT=$PWD/build/bench
build/bench/Release/HashmarkBench /tmp/hashmark-bench Hashmark/Resources/Vendor/mermaid.min.js
scripts/measure-open-sizes.sh /tmp/hashmark-bench/bench-*-1.md
scripts/measure-lazy.sh <prose.md> <code.md>

# Live-reload scenarios without XCTest (Debug build): append, rewrite, atomic rename, delete + recreate,
# conflicts, cursor/scroll preservation, Reduce Motion; writes a highlight snapshot PNG
HASHMARK_SELFTEST=live-reload HASHMARK_SELFTEST_OUT=/tmp/hashmark-selftest \
  build/DerivedData/Build/Products/Debug/Hashmark.app/Contents/MacOS/Hashmark
```

The UI tests need the app and the test runner signed by the same team. The app is sandboxed, and the sandbox lets it read a file the runner wrote to its own container only when both carry one Team ID, which ad-hoc signing does not. Copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` and set your team. Without it the UI tests skip with that instruction instead of failing to launch. The shipping sandbox is unchanged.

Setting `HASHMARK_SNAPSHOTS=/some/folder` (as `TEST_RUNNER_HASHMARK_SNAPSHOTS` for xcodebuild) makes `WindowIntegrationTests` write window snapshots there.

## Icon

`art/icon/hashmark-icon.svg` is the master. `hashmark-icon-small.svg` has thicker crossbars for 16 and 32 px. `python3 scripts/make-icon-svg.py` regenerates both, and `swift scripts/render-icon.swift art/icon <appiconset>` rasterizes every size.

## Layout

| Path | Purpose |
| --- | --- |
| `HashmarkCore/` | **Shared framework**, embedded once and used by the app and both Quick Look extensions: preprocessor (front matter, math), cmark-gfm renderer, sanitizer, highlight.js and KaTeX engine, emoji, task-list and table editing, rich-paste conversion, CSP template, themes, stylesheet, Quick Look rendering |
| `Hashmark/Preview/` | Locked-down WKWebView, `md-preview:` scheme handler, Mermaid renderer, preview pool |
| `Hashmark/Editor/` | Editor text view, highlighting, Live mode (styler and layout manager), smart paste and drop, Vim engine |
| `Hashmark/Document/` | NSDocument, window controller, sidebar, Open Quickly, command palette, statistics |
| `Hashmark/App/` | App delegate, menus, settings migration, first-run prompts, open-time tracing |
| `HashmarkQuickLook/`, `HashmarkThumbnail/` | Finder Quick Look preview and thumbnail extensions |
| `HashmarkCore/CLI/`, `HashmarkCLI/` | The `hashmark` command and its MCP server, embedded at `Contents/Helpers/hashmark` in Debug builds and the direct download (`Direct`), not in the App Store app |
| `HashmarkiOS/`, `HashmarkiOSThumbnail/` | The iPhone and iPad reader, and its Files thumbnail extension |
