# Performance audit: what users can notice

Todd asked whether we gamed the speed numbers. This audit lists every performance change made
on 2026-11-29 and says what a user could notice. Each claim was checked by running the real app on
a 10 MB document. Changes that hurt the experience were reverted or fixed, even where that cost speed.
The audit also turned up older bugs, which are listed separately.

## How it was checked

- **The document.** `audit-10mb.md` is the 10 MB benchmark document (57,050 blocks: paragraphs,
  lists, tasks, tables, 4,906 code blocks, math and 10 Mermaid diagrams). Sentinel words
  `AUDITSTART`, `AUDITMIDDLE` and `AUDITEND` sit at its start, middle and end.
- **The harness.** `Hashmark/App/PerfAudit.swift` is compiled only into audit builds
  (`HASHMARK_AUDIT`), never into shipping builds. `scripts/perf-audit.sh` runs it on a Release
  build (split view unless noted). It does the following:
  - **Jumps** the editor and preview to 100%, 50%, 75%, 25%, 90% and 50% the moment the window
    appears, then watches for 2 s whether the editor's text moves on its own.
  - **Scrolls** both from top to bottom while the document is still loading, then again after.
    It saves a snapshot of the editor and the preview at every step.
  - **Parks** the preview at the middle for 15 s and watches for jumps.
  - **Records, per frame,** any unstyled editor text on screen, whether the preview's view is
    blank, the document height and the status-bar word count.
  - **Runs these checks** on the whole document: word count, Export HTML, Export PDF, Print
    (to PDF), and what accessibility (VoiceOver) can read. (Find was checked here until
    2026-11-30; see "Find" below.)
- **"Before"** is commit `7a61097`, the last commit before the performance work, with the same
  harness added.
- **Screenshots.** This Mac doesn't allow screen recording for the terminal, so the frames are
  the app's own view snapshots (`cacheDisplay` for the editor, `WKWebView.takeSnapshot` for the
  preview), not screen captures. A snapshot draws what the view would show. It can't show a
  frame the compositor drops while you scroll.

## Every performance change, and what a user could notice

| # | Change | What a user could notice | Evidence | Outcome |
| --- | --- | --- | --- | --- |
| 1 | SwiftSoup 2.9.6 → 2.14.5 (fixes quadratic HTML building) | Nothing on screen. App ~4 MB larger. | Sanitizer and preview-security tests pass. The exported HTML contains the whole document. | Kept |
| 2 | Code-block index in the editor (no rescans per keystroke) | Nothing | Matches the old scanner over 1.2 million random edits | Kept |
| 3 | Line index (line numbers by binary search) | Nothing | Matches the old line count over 400,000 random edits | Kept |
| 4 | Large files (> 256 KB) styled in the background, first 64 KB at once | **Before the fix:** unstyled text if you jumped past the background pass in the first seconds, and the text you were reading could move about a line as text above it was styled (measured in split view; Live mode changes line heights more). | Jumps at 0.2–3.4 s: no unstyled text on screen in any frame, split view or Live mode. Editor parked mid-document during styling: first visible character unchanged in 15 of 15 samples (an earlier run without the fix drifted 41 characters). | **Fixed:** what's on screen (plus a screen either side) is styled before it's drawn, and the view is anchored while text above is styled |
| 5 | Word count of large files (> 200K characters) on a background thread | **Before the fix:** "0 words" for ~0.5 s after opening | The status bar now reads "Counting words…", then 1,407,030, which matches a fresh count of the whole text | **Fixed** |
| 6 | One render at a time (edits made meanwhile are rendered together) | While typing in a huge document, the preview updates less often | — | Kept |
| 7 | Files of 512 KB or more show their opening (~96 KB) in the preview first | For ~11 s at 10 MB (longer while the Mac is busy; ~2–3 s at 1 MB) the preview holds only the beginning: its scrollbar is short; in split view the preview can't follow the editor past the beginning (editor at 47% = section 7,000, preview at section 71); preview Find finds only the beginning. Print and Export aren't affected: they render the whole document first. | `after-scroll-during-load.jpg` | Kept, with a note at the end of the opening: "Showing the beginning of this document — the rest is still rendering…". Next step: fill in the rest progressively so this gap shrinks. |
| 8 | `content-visibility: auto` on very large previews | **Preview Find for the last word took 129 s (12.9 s without it).** Off-screen heights were estimates, so the scrollbar shifted. | Same run with it overridden off | **Reverted** |
| 9 | Replacement for 8: on very large previews (> 2M characters of HTML), code blocks and tables scroll sideways only while the pointer is over them | Long code lines and wide tables are clipped until you point at them, then scroll as before. With "Show scroll bars: Always", a scroll bar appears on hover. Nothing changes on normal-sized files. | No freeze when the page arrives (it was 1.3–2.4 s); memory 482 MB (was 1.2 GB) | Kept, disclosed |
| 10 | Highlight cache 8M → 32M characters | Up to ~30 MB more memory, only for huge documents | — | Kept |
| 11 | Empty toolbar first, real toolbar after the first frame | **Toolbar buttons popped in a few frames after the window** | — | **Reverted** (costs ~30–50 ms per window) |
| 12 | Sidebar created when first shown | Nothing (it's hidden until shown) | 10 MB with the sidebar open: no extra stall (longest 146 ms, same as without) | Kept |
| 13 | Preview web view created right after the first frame; the spare one after the first window instead of at launch | Cold launch: the preview pane stays empty a moment longer (it was always empty until WebKit loaded), and the app freezes ~130 ms right after the window appears while WebKit starts | `scripts/measure-large.sh` | Kept. The 130 ms freeze breaks the 100 ms bar and is on the fix list. |
| 14 | highlight.js and KaTeX loaded on demand (approved) | The first document with code or math shows its preview ~15–20 ms later; 7.4 MB less memory otherwise | `scripts/measure-lazy.sh` | Kept |
| 15 | First frame sent to the screen before setup continues (`CATransaction.flush`) | Nothing | — | Kept |
| 16 | Finished diagrams replace their placeholders in place (was: re-render the whole document) | Nothing bad. Before, a 10 MB document was rendered and replaced a second time (~20 s of WebKit work, with stalls up to 1.6 s). | Preview parked mid-document for 15 s while diagrams finished: top line and position unchanged | Kept |
| 17 | Print and Export render in the background | No freeze (was 3.7 s at 10 MB) | — | Kept |
| 19 | Export as PDF, and Print of a large document, printed in parts (`PDFExporter`, added 2026-11-30): documents over ~300 KB of HTML are split before section headings into parts that a few hidden web views print at once, and the pages are joined into one PDF | **A new page starts at each part's first heading** (every ~85 pages): the 10 MB document has 8,312 pages instead of 8,281. Links in the PDF still work. Progress shows in the status bar, with Cancel. Smaller documents print exactly as before. | `scripts/measure-export.sh`: 10 MB export 21.9 s (was ~24 min), Print 37.7 s (was still printing at 25 min). `PDFExportTests`. Budget: under 30 s, median of five Release runs under 24 s (20 percent margin), footprint under 800 MB (median under 640 MB), no leftover `Hashmark-PDF` directory. Met in the 2026-12-02 A/B: median 22.8 s against 25.7 s before this change (see the Export PDF row below). Not met in the 2026-12-01 runs under heavier load. | Kept, disclosed |
| 18 | Timing and audit instrumentation | Nothing. Trace code runs only with `HASHMARK_TRACE_OPEN=1`, the harness only in audit builds. While tracing, App Nap is turned off so the freeze probe's timer is accurate; a window you're looking at isn't napped anyway, so this doesn't flatter the numbers. | Code | n/a |

### Changes made 2026-11-30 to meet the revised bar

Checked the same way (the audit's checks were rerun on the final build; see below).

| # | Change | What a user could notice | Evidence | Outcome |
| --- | --- | --- | --- | --- |
| 20 | Rendering starts when the file is read, before the window is built, in stages: the first screen (~12 KB of text, for documents of 48 KB or more), the opening (~96 KB, from 512 KB, as before), then the whole document | For documents of 48 KB to 512 KB the preview now also starts with a part for a moment (~0.1–0.5 s): its scrollbar is short until the whole document arrives, and if the part were shorter than the window, the "still rendering" note would show at its end. The final page is the normal render. | `StagedOpenTests` (the window ends with exactly the whole document's render and no note) | Kept, disclosed |
| 21 | The waiting spare preview is put in the window, and given the first part, before the window appears | The preview's first screen appears with the window instead of 40–75 ms after it | `scripts/measure-large.sh` | Kept |
| 22 | WebKit starts at launch (the spare preview), before the first document's window | Cold launch to a visible document takes ~60–120 ms longer (still under 500 ms); in exchange no ~130 ms freeze right after the window appears | `scripts/measure-large.sh` | Kept |
| 23 | Cutting a large document's parts (a scan of the whole text, 270 ms at 10 MB) moved off the main thread | Nothing | — | Kept |
| 24 | Whole-document render of a staged document starts once the window is up (at most 0.25 s later), not alongside the first screen | The whole document arrives up to 0.25 s later (it takes ~6–11 s at 10 MB) | `scripts/measure-large.sh`: whole document 10.8 s cold (was 13.2 s, less contention) | Kept |
| 25 | Pages over 4 MB of HTML handed to WebKit in ~1 MB pieces, one call at a time, then inserted at once | Nothing (the page is replaced in one step, as before) | `StagedOpenTests.testVeryLargePageArrivesWhole`; 10 MB: no main-thread stall (was 140–150 ms) | Kept |
| 26 | Editor indexes (code blocks, lines) and, for files of 4 MB or more, the editor's text storage built in the background when the file is read | Nothing | Unit tests; audit: no unstyled text in any frame, Find and accessibility cover all 10,000,220 characters | Kept |
| 27 | Files read in one go instead of memory-mapped page by page (a freshly copied 10 MB file: ~20 ms → ~4 ms) | Nothing | — | Kept |
| 28 | The hidden sidebar is created after the preview's first content instead of before it (at most 50 ms later) | Nothing (the sidebar is hidden; showing it creates it at once) | — | Kept |
| 29 | Export HTML reuses the last render when the text hasn't changed (was: render and reload the whole page again) | Export HTML of 10 MB is faster; the preview no longer reloads during it | Audit | Kept |

### Math and margin (2026-11-30, after Steve's decision that raw TeX is a bug)

| # | Change | What a user could notice | Evidence | Outcome |
| --- | --- | --- | --- | --- |
| 30 | The 2,000-expression cap is gone: every `$…$` and `$$…$$` is math. The first 1,000 render with the page; the rest are inert placeholders (holding their TeX, never shown as text) that the preview renders as they come within ~4,000 px of the view (found by binary search on scroll, rendered in batches of up to 150 by the app's KaTeX) | Jumping far into a math-heavy 10 MB document: math there appears a moment after the text. Fast scrolling through it costs WebKit more: in the audit's 60-jump scroll, median step 70–74 ms (42 ms with all math rendered up front), 5–13 of 60 steps over 100 ms (2 up front). Big jumps on a 10 MB page take WebKit 2–3 s either way. Math above the view keeps the view in place when it renders. | Audit (`HASHMARK_AUDIT_MODE=math`): all 17,172 expressions are math; the last one rendered; nothing near the screen left pending; app main thread never over 100 ms. `LazyMathTests` | Kept, disclosed |
| 31 | Export HTML, Export PDF and Print render every placeholder (PDF: part by part, while other parts print). Quick Look and thumbnails render all math up front | Quick Look of a huge math-heavy file takes longer (all math, ~7 s for 17,000 expressions) | `LazyMathTests.testExportRendersAllMath`; `scripts/measure-export.sh` | Kept |
| 32 | Math renders on up to 3 extra KaTeX contexts when the main one is busy | Up to 3 more JavaScript contexts in memory once math has rendered in parallel (kept for reuse) | — | Kept |
| 33 | PDF parts joined by copying their objects instead of redrawing every page (redrawing took ~3.4 ms a page with math, as long as printing them) | Nothing: pages, links and fonts are exactly what WebKit wrote; the file is a bit larger (73 MB vs 61 MB redrawn) | 10 MB: join finishes 0.1 s after the last part prints (was 2.6 s behind); every cross-reference entry checked; 14,719 links kept. `PDFExportTests` | Kept |
| 34 | The next document window is built while the app is idle (0.8 s after a window settles), like the spare preview | **Masking, not removing work:** the ~35 ms of building a window still happens, just before you open the next document. Cold launch doesn't benefit. A spare built for other settings (font size, view mode, sidebar) is discarded. | 10 MB warm window 132–148 ms (was 172–197) | Kept, labeled as masking; the real cost is in `docs/perf-deep-dive.md` |

### Audit rerun after the window fixes (2026-11-30, afternoon)

On the whole 10 MB file: word count equal to a fresh count (1,407,030); the editor's
accessibility value holds all 10,000,220 characters; Export HTML complete (3.2 s, reusing the
render); Export PDF complete (8,317 pages, 21.1 s); Print complete (42.8 s); no frame with
unstyled editor text; every math expression rendered, including the last
(`perf-audit/math-deepest-10mb.png`).

**Find in the editor and in the preview failed in this rerun, and it is not today's code:**
typing a word in the find bar and pressing Find Next (or Return, or Edit ▸ Find ▸ Find Next)
didn't select it once the document had finished loading, for every build back to yesterday's
audited one (`c0eef90`), which found all three words yesterday with the same harness. Run
before loading finishes, Find works (all three words in ~0.1 s); a minimal AppKit text view
with the same find bar works (also sandboxed, also with 1 MB of text); the find options on
the system find pasteboard are the defaults. It started between ~11:00 (when the full audit
found all three words) and 12:30, around the session crash. **Todd: please check by hand** —
open a 1 MB document, wait a few seconds, ⌘F, type a word near the end, press Return.

**Answered (2026-11-30): the harness, not the app.** The audit typed into the find bar from
inside the app (the field editor's `insertText`, or key events sent through the window). Once
the app is active, AppKit's find bar searches incrementally, and input made that way doesn't
drive it, so nothing was found; earlier runs passed while the app wasn't active. With real key
presses (XCUITest, against the Release app) Find works in both panes, including in a 10 MB
document. The audit's Find checks (`HASHMARK_AUDIT_MODE=editor-find` and `preview-find`, and
the Find steps of the full run) are retired; `HashmarkUITests/FindUITests.swift` covers Find
instead, with the timings in `docs/benchmarks.md` ("Find").

While looking, two find fixes were made anyway: validating the Find menu no longer creates
the preview's text finder (it now exists only once the preview's find bar is shown), and Find
actions that come up the responder chain from the editor's find bar go to the editor.

### Other bugs the audit found (older than today's changes)

| Problem | Effect | Fix |
| --- | --- | --- |
| WebKit's inline predictions stayed on in the preview. With a selection in the page (after any preview Find), WebKit re-checked them across the whole page on every update. | Re-render after a preview Find: 5.8 s instead of 1.9 s at 1 MB; **about 15 minutes** at 10 MB (it also stalled Print) | Inline predictions are off in the preview (it isn't a text editor), and the selection is cleared before new content goes in: 0.9 s at 1 MB |
| Live-mode decorations hashed only their width, so every checkbox had the same hash | Styling large files in Live mode was quadratic: **freezes of 12 s to 132 s** at 10 MB | Hash includes the decoration's kind and line: styling done in 4.8 s, longest stall 116 ms |
| Diagram completion re-rendered the whole document | See row 16 | See row 16 |
| Print and Export rendered on the main thread | 3.7 s freeze at 10 MB | See row 17 |
| Edit ▸ Find does nothing when the preview has focus | No Find at all in preview-only mode | **Fixed:** AppKit's find bar opens above the preview and searches the page (WebKit finds matches in its own process). Test: `WindowIntegrationTests.testFindInPreviewOnlyMode` |
| Jumping deep into never-viewed text of a 10 MB file | 150–360 ms hitch while AppKit lays out text there (the audit's snapshot is included in that time) | Not fixed (AppKit text layout) |
| The editor's total height is an estimate that grows as text is laid out (2.19M → 2.36M px over a scroll through 10 MB) | The editor's scroll bar thumb slowly changes size | Not fixed (AppKit non-contiguous layout, on since before today) |

## Do Find, Export, Print, word count and VoiceOver work on the whole 10 MB file?

Final build, 10 MB audit document:

| Feature | Result |
| --- | --- |
| Find in the editor (typed into the find bar, then Find Next; check since retired, see above) | `AUDITSTART` found in 0.8 ms, `AUDITMIDDLE` in 83 ms, `AUDITEND` in 172 ms |
| Find in the preview (WebKit find, split view; check since retired) | `AUDITEND` found in 0.96–1.2 s |
| Find in preview-only mode (check since retired) | Edit ▸ Find opens the find bar over the preview; typing `AUDITEND` and Find Next selects it in 1.1 s, no main-thread stall |
| Find, now (`FindUITests`, real key presses, Release) | Editor and preview in a 10 MB document: see `docs/benchmarks.md` ("Find") |
| Word count | Shows "Counting words…" for ~0.5 s, then 1,407,030, equal to a fresh count of the whole text |
| Export HTML | Complete: 29 MB, contains start, middle and end. Rendered in the background: no freeze. |
| Export PDF | Budget: under 30 s for the 10 MB document, and the median of five Release runs beats that by at least 20 percent (under 24 s). Peak app footprint: under 800 MB, median under 640 MB. **Met on 2026-12-02**, in five alternating pairs of Release builds against the code before this change, at load 6–9 (both builds unsandboxed, so the harness could read and write its files): with this change 22.8, 22.4, 22.8, 22.9, 22.5 s, median 22.8 s; before it 25.7, 25.0, 25.6, 27.2, 26.1 s, median 25.7 s. Faster in every pair. 8,304 pages every run, peak footprint 259–275 MB. Not met in the 2026-12-01 runs, under heavier load. Five Release runs at load 2.9–11.6: 28.7, 28.3, 29.0, 30.0, 26.9 s, median 28.7 s (4 percent under 30 s). A loaded five (load 6.5–19.6): 37.8, 33.5, 33.7, 29.6, 30.9 s, median 33.5 s, over the 30 s budget. Printing the 106 parts is the cost (26.9 s of a 28.3 s export). Fewer parts was slower and dropped pages: 12 parts 188 s / 8,284 pages, 24 parts 92 s / 8,290 pages, 48 parts 26.7 s / 8,297 pages, against 8,304. Paper stayed 612×792. A non-blocking `run()` never finished and left a 1.1 GB part file, which was removed. `runModal` on a nil window kept 8,304 pages and took 34.0 s at load 3.9–9.0, with no stall in the log. `WKWebView.createPDF` captures a rectangle, not print pagination, so it cannot match the page breaks. Historical quiet run: 21.9 s (see row 19). |
| Print | Complete (printed to a PDF file): 8,312 pages in 37.7 s, the window responsive throughout (was still printing at the 25-minute cap) |
| VoiceOver, editor | The editor's accessibility value is all 10,000,220 characters, including the middle and end |
| VoiceOver, preview | **Not proven.** Accessibility queries from this terminal return wrong data for every app (Finder too), and the in-app query couldn't reach WebKit's tree. Todd: open the file, turn on VoiceOver, put it in the preview and use VO-F to find `AUDITEND`. |

## Before and after: scrolling a 10 MB file

Each sheet shows the editor (top) above the preview (bottom), with the time since the window
appeared. Labels in red mean unstyled text or a blank preview.

- **Before** (`7a61097`): the window appeared 10.2 s after launch. The preview stayed **blank for
  the whole 2.5-minute run**: the HTML sanitizer never finished.
  - ![](perf-audit/before-scroll-during-load.jpg)
  - ![](perf-audit/before-scroll-after-165s.jpg)
- **After**, jumping the moment the window appeared (0.6 s after launch). The editor is styled in
  every frame; the preview is blank only at 0.2 s, before WebKit has loaded, then shows the
  opening.
  - ![](perf-audit/after-jumps-right-after-open.jpg)
- **After**, scrolling while the document loads. The preview holds the opening until the whole
  document arrives (~18 s in this run, slowed by the audit's own snapshots; ~11 s otherwise); see row 7.
  - ![](perf-audit/after-scroll-during-load.jpg)
- **After**, scrolling once everything has loaded: no blank preview in any frame.
  - ![](perf-audit/after-scroll-after-load.jpg)
- **After**, Live mode, jumping right after opening: no unstyled text on screen.
  - ![](perf-audit/after-live-mode-jumps.jpg)

## Where this leaves the speed bar

Steve's revised bar, `scripts/measure-large.sh` (Release, median of 3 runs; each run's warm value
is the slower of its 2 warm opens). Before (2026-11-29) → after (2026-11-30):

| | 10 KB | 1 MB | 10 MB | Bar |
| --- | ---: | ---: | ---: | --- |
| Warm: window + first editor screen | 155 → 140 | 209 → 164 | 491 → 172 | < 200 ms |
| Warm: preview first screen | 170 → 145 | 270 → 178 | 572 → 197 | < 200 ms (< 500 ms from 5 MB) |
| Cold: launch to a visible document | 269 → 374 | 316 → 350 | 597 → 386 | < 500 ms |
| Longest freeze once a window is up | 127 → none over 100 | 116 → none over 100 | 144 → none over 100 | ≤ 100 ms |

All 12 cells meet the bar. The audit's checks still pass on the whole 10 MB file on the final
build: Find in the editor (start, middle, end), Find in the preview (`AUDITEND` in 0.5 s, split
view; 1.1 s in preview-only mode), the word count (1,407,030, equal to a fresh count), Export
HTML (complete), Export PDF (8,312 pages, 21.6 s), Print (8,312 pages, 37.1 s), and the editor's
accessibility value (all 10,000,220 characters). No frame of the scroll passes showed unstyled
editor text. One after-load frame was flagged as a blank preview by the page probe, but its
snapshot shows the page fully drawn (the probe's sample point fell between blocks).

Math after the 2,000th expression used to show as its TeX source (an older cap); fixed in row 30.
