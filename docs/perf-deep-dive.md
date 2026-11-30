# Performance deep dive: where the time goes, and what to do about it

Todd asked for a real picture of where Hashmark spends its time, and for proper optimizations
rather than benchmark tricks. This document measures every phase of opening a document at
10 KB, 1 MB and 10 MB, cold and warm. It labels each speed-up made so far as either removing
work or masking it, and compares three architectures with projected numbers. It ends with a
recommendation and a time-boxed spike plan. No code on main changed for this investigation.

Measured 2026-11-30 on a Mac14,15 (Apple M2, 4 performance + 4 efficiency cores), macOS 27.2.1,
Release builds. The machine was busy (load average 3–9: Chrome and other apps), which is real
life but adds noise.

## Summary

- **The window, not the preview, is now the first-pixel cost.** A warm open of any size spends
  80–160 ms on the main thread, almost all of it in AppKit. Building and ordering in the
  window, the toolbar (which macOS 26 renders partly with SwiftUI), first text layout and the
  first frame commit dominate. Five specific costs are fixable: recalculating the key-view loop
  when the window joins its tab group (20–25 ms per open), our layout manager's glyph delegate
  bridging attribute dictionaries (11–34 ms), the toolbar (16–21 ms warm, 86 ms cold), the
  syntax styling of the first 64 KB before the first frame (up to 18 ms), and a Mermaid web view
  created during cold launch (~47 ms).
- **The whole-document cost is in our pipeline, then WebKit.** For a cold 10 MB open (20 s of
  CPU across threads), highlight.js running in JavaScriptCore is 32% and the garbage collection
  it causes another 20%. Our Swift HTML generation is 10%, SwiftSoup 8%, and WebKit style and
  layout of the 29 MB page 13%. Warm, with code highlighting cached, our HTML generation and
  SwiftSoup are 42% and WebKit style and layout 30%.
- **Parsing is not the problem.** cmark-gfm is 1–2% of the CPU at every size.
- **Several of today's speed-ups mask cost rather than remove it** (table below). They're
  honest (nothing is hidden from the user) but they don't make the work smaller, and most do
  nothing for a cold launch.
- **Recommendation: keep WebKit and fix the real costs (option A),** in this order: the five
  window costs; native code highlighting (projected −10 s of CPU on a cold 10 MB open); HTML
  generated straight from cmark's tree without SwiftSoup (−3 s of CPU at 10 MB, −4 MB of app
  size); incremental preview updates for edits; and the editor's syntax styling off the main
  thread. In parallel, run a two-day spike on a native TextKit 2 preview (option B), the only
  route to a preview whose cost depends on what's on screen rather than the document's size.

## How it was measured

- **Instruments, scripted.** `xctrace record` with Time Profiler and os_signpost, across all
  processes, so WebKit's web content processes are included. The app is a Release build with
  symbols kept (stripping doesn't change speed). Each run is a cold launch on the document, then
  two warm opens in the running app, the same scenario as `scripts/measure-large.sh`.
- **Signposts.** On the `perf-deep-dive` branch (not on main), every existing trace mark is
  also an os_signpost event, so phases line up exactly with Time Profiler samples. Phases:
  open → **first editor pixel** (the window's first frame sent to the screen), → **first
  preview pixel** (first content inserted in the preview, window on screen), → **whole
  document** in the preview.
- **Attribution.** Each running sample (1 ms) is assigned to the most specific subsystem on its
  stack, by symbol and binary: JavaScriptCore running highlight.js or KaTeX; Mermaid; SwiftSoup;
  cmark-gfm; our Swift HTML generation (preprocessor, sanitizer); editor syntax styling;
  TextKit; the toolbar (AppKit and its SwiftUI); AppKit window, layout and display; WebKit
  HTML parsing, style, layout and paint in the web content process; and the IPC and JS bridge
  on each side. "ms of CPU" is a sample count. Across threads it can exceed wall-clock time.
- **Caveat.** Profiling every process slows things down: profiled cold launches were 20–40%
  slower than `measure-large.sh` reports. Use the tables for proportions, and
  `measure-large.sh` (median of 3 runs, unprofiled) for absolute times: 10 KB / 1 MB / 10 MB
  warm window 80 / 122 / 148 ms, warm preview 85 / 130 / 150 ms, cold 430 / 405 / 436 ms.

## 1. Where the time goes

### Phases (profiled)

| Phase (ms, profiled) | 10 KB cold | 10 KB warm | 1 MB cold | 1 MB warm | 10 MB cold | 10 MB warm |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| to first editor pixel (window shown) | 694 | 105 | 432 | 131 | 487 | 158 |
| to first preview pixel | 120 | 4 | 137 | 3 | 183 | 3 |
| to whole document in preview | 0 | 0 | 1590 | 750 | 13687 | 6604 |

### First editor pixel: main thread

**10 KB warm: main thread, open → first editor pixel** (105 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| AppKit window / layout / display | 28 | 35% |
| Toolbar (AppKit + SwiftUI) | 17 | 22% |
| WebKit paint / compositing | 15 | 19% |
| TextKit layout/storage | 13 | 16% |
| Our code, other (Hashmark) | 4 | 5% |
| Syntax styling (editor) | 1 | 1% |
| WebKit IPC / JS bridge (app side) | 1 | 1% |

**1 MB warm: main thread, open → first editor pixel** (131 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| AppKit window / layout / display | 29 | 26% |
| TextKit layout/storage | 23 | 20% |
| Syntax styling (editor) | 18 | 16% |
| Toolbar (AppKit + SwiftUI) | 17 | 15% |
| WebKit paint / compositing | 14 | 12% |
| Our code, other (Hashmark) | 7 | 6% |
| WebKit IPC / JS bridge (app side) | 4 | 4% |
| File read / decode | 1 | 1% |

**10 MB warm: main thread, open → first editor pixel** (158 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| TextKit layout/storage | 44 | 33% |
| AppKit window / layout / display | 31 | 23% |
| Toolbar (AppKit + SwiftUI) | 22 | 17% |
| WebKit paint / compositing | 12 | 9% |
| Syntax styling (editor) | 9 | 7% |
| Our code, other (Hashmark) | 8 | 6% |
| File read / decode | 4 | 3% |
| WebKit IPC / JS bridge (app side) | 2 | 2% |

**1 MB cold: main thread, launch → first editor pixel** (432 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| Toolbar (AppKit + SwiftUI) | 86 | 28% |
| AppKit window / layout / display | 52 | 17% |
| WebKit IPC / JS bridge (app side) | 52 | 17% |
| Our code, other (Hashmark) | 50 | 16% |
| TextKit layout/storage | 28 | 9% |
| WebKit paint / compositing | 25 | 8% |
| Syntax styling (editor) | 9 | 3% |
| JavaScriptCore garbage collection / other | 1 | 0% |
| Our code, other (HashmarkCore) | 1 | 0% |


The warm "to first preview pixel" phase is 3–4 ms because the preview's first part is already
in WebKit when the window appears (the spare preview gets it before the window is shown). Cold,
it's 120–183 ms: WebKit's first page load after launch. The whole document isn't a separate
phase below 48 KB, because the first render is the whole document.

### The window: setting up DocumentWindowController (cold launch, 1 MB, profiled)

From creating the window controller to its first frame, the cold path takes 215–294 ms profiled
(~190 ms unprofiled):

| Step | ms | What it is |
| --- | ---: | --- |
| Text view and layout manager | 10 | `MarkdownTextView.makeScrollable` |
| Split views | 26 | Two nested `NSSplitViewController`s, restoring their autosaved positions |
| Content view controller | 14 | `window.contentViewController =`: loads the view tree |
| Toolbar | 25 | Creating `NSToolbar` and its items (more again when it's laid out) |
| Text in, highlight, select | 34 | 13 + 8 + 13 ms; at 10 MB, 18 + 8 + 19 ms |
| `super.showWindow` | 59 | Ordering the window in: tab group, key-view loop, toolbar layout (with SwiftUI) |
| First frame | 39 | `displayIfNeeded` and the Core Animation commit |

Before that, a cold launch spends 85–190 ms creating the first WebKit web view (so it's ready
for the document) and ~120–180 ms in `NSApplication` launch and the main menu.

**Specific costs found in the stacks** (ms per open, main thread, profiled):

| Cost | 10 KB warm | 1 MB warm | 10 MB warm | 1 MB cold | Fix |
| --- | ---: | ---: | ---: | ---: | --- |
| Key-view loop recalculated as the window joins its tab group | 22 | 20 | 25 | — | Give the window an explicit key-view loop and turn off automatic recalculation; measure |
| `LiveLayoutManager` glyph delegate bridging attribute dictionaries (even outside Live mode) | 11 | 15 | 34 | 12 | Return early outside Live mode; read attributes without bridging to Swift dictionaries |
| Toolbar (AppKit + SwiftUI) | 16 | 17 | 21 | 86 | Fewer or simpler toolbar items in the default set; measure each item |
| Syntax styling of the first 64 KB before the first frame (regex), plus an index rescan of the whole text as it went in (first listed as "regex on the first selection"; the stacks showed it under the text going in) | 1 | 18 | 9 | 9 | Style only the first screen before the first frame; skip index upkeep while the text goes in |
| First Core Animation commit | 17 | 16 | 20 | 28 | Inherent (the first frame) |
| Mermaid web view created during cold launch | — | — | — | ~47 (10 KB) | Create it only when a document has a diagram |
| WebKit web view created before the first window | — | — | — | 22 (+85–190 launch) | Inherent to WebKit; a native preview would avoid it |

### Results of the window fixes (2026-11-30, spare window off)

Each measured before and after with `measure-large.sh` (`SPARE_WINDOW=0`, median of 6 warm opens
or 3 cold launches; load average 3–6, so a few ms is noise):

| Fix | Measured |
| --- | --- |
| Key-view loop worked out when keyboard navigation needs it | Its cost 13.8 → 0 ms (10 KB), 14.7 → 0 ms (1 MB); first frame 172.4 → 163.1 ms at 1 MB (at 10 KB unchanged: part of it was the view tree's first layout, which now happens at first display) |
| Glyph generation left to AppKit outside Live mode | Window build 71.0 → 58.3 ms (1 MB), 77–79 → 49.4 ms (10 MB); first frame 166.4 → 152.8 ms (1 MB), 185.5–190.8 → 158.8 ms (10 MB) |
| Only the first screen styled before the first frame; no index rescan while the text goes in | Styling at open 8.3 → 1.8 ms; first frame 152.8 → 144.9 ms (1 MB), 158.8 → 149.7 ms (10 MB) |
| Diagram web view created after the first frame | Cold launch to visible document 435 → 368 ms (10 KB, one diagram); never created for a document without diagrams |
| Toolbar | **Not changed**: see below |

**The 12 cells after the fixes** (`scripts/measure-large.sh`, Release, median of 3 runs; the
1-minute load average at each launch in the last row; it was 3.9–11.7, no lower all day):

| Spare window | | 10 KB | 1 MB | 10 MB |
| --- | --- | ---: | ---: | ---: |
| **Off** (the real cost) | Warm: window + first editor screen | 148 ms | 163 ms | 168 ms |
| | Warm: preview first screen | 154 ms | 173 ms | 172 ms |
| | Cold: launch to a visible document | 366 ms | 390 ms | 376 ms |
| | Longest freeze once a window is up | none over 100 ms | none | none |
| | Load average at the 3 launches | 3.9 / 5.9 / 5.3 | 5.0 / 11.7 / 10.4 | 9.2 / 7.2 / 10.4 |
| **On** | Warm: window + first editor screen | 84 ms | 98 ms | 139 ms |
| | Warm: preview first screen | 92 ms | 112 ms | 144 ms |
| | Cold: launch to a visible document | 360 ms | 389 ms | 389 ms |
| | Longest freeze once a window is up | none over 100 ms | none | none |
| | Load average at the 3 launches | 6.6 / 6.3 / 5.7 | 5.2 / 4.7 / 4.4 | 4.4 / 4.2 / 3.9 |

All 24 cells meet the bar (no cell missed, so none was rerun). Cold launch is under 400 ms at
every size in both, as a median; two single launches were over (415 ms off, 404 ms on).

Before and after pictures of a window and of two tabbed windows (drawn by AppKit inside the app;
this Mac blocks screen recording for the terminal): the tabbed windows are pixel-identical; the
single window differs only in 68 pixels, the blinking text cursor at line 1.
`perf-audit/window-before-window-fixes.png`, `perf-audit/window-after-window-fixes.png`,
`perf-audit/tabs-before-window-fixes.png`, `perf-audit/tabs-after-window-fixes.png`.

### The toolbar: what it costs, and the options (for Steve; not changed)

Measured in the app over 12 warm opens per variant (10 KB document, spare window off), plus the
cold launch of each run:

| Toolbar | Warm first frame | Cold launch |
| --- | ---: | ---: |
| As shipped | 118.5 ms | 351–384 ms |
| No toolbar at all (the most any change could save) | 77 ms (**−42 ms**) | 258–288 ms (**−95 ms**) |
| Without the view-mode segmented control | −9 ms | |
| Without the formatting segmented control | −9 ms | |
| Without both segmented controls | −22 ms | |
| Without the remote-media button | −4 ms | |
| Without the Print button, or the sidebar button and its separator | ≈0 (noise) | |

What remains (~17 ms warm with no items) is the toolbar itself: macOS 26 draws each item on a
"glass" platter, partly with SwiftUI, and lays items out with Auto Layout.

**Tried, with no visual change, none faster than the noise:** setting the toolbar style before
installing the toolbar; not autosaving its configuration; giving the item views fixed sizes (so
AppKit doesn't measure them); native item groups (`NSToolbarItemGroup`) instead of segmented
controls.

**Options that would change the toolbar** (each saving measured above):

1. **Formatting buttons into one menu** (a single "Format" pull-down toolbar item instead of five
   segments): about −9 ms per window. Formatting takes two clicks instead of one; the keyboard
   shortcuts are unchanged.
2. **View mode as a pull-down or a single toggle** instead of four segments: about −9 ms. The
   current mode is less visible at a glance; ⌘1–⌘4 unchanged.
3. **Remote media button out of the default set** (still available via Customize Toolbar and the
   View menu): about −4 ms.
4. **All of the above:** about −22 to −26 ms warm and a share of the ~95 ms cold.
5. **Keep it as is.** The spare window already hides the warm cost for the second and later
   documents, and the cold launch is under 400 ms without changing the toolbar.

![](perf-deep-dive/10mb-warm-first-editor-pixel-main.jpg)

![](perf-deep-dive/1mb-cold-launch-main.jpg)

### The whole document

**10 MB cold: first preview → whole document (CPU across threads)** (13687 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| App background: JS: highlight.js / KaTeX (JavaScriptCore) | 6412 | 32% |
| App background: JavaScriptCore garbage collection / other | 3892 | 20% |
| App background: Preprocess / HTML generation (Swift) | 1995 | 10% |
| App background: SwiftSoup HTML parse/tree | 1665 | 8% |
| WebKit main: WebKit style | 1446 | 7% |
| WebKit main: WebKit layout | 1231 | 6% |
| App main: Syntax styling (editor) | 993 | 5% |
| WebKit main: WebKit JS (bridge) / IPC decode | 597 | 3% |
| WebKit main: WebKit HTML parse | 526 | 3% |
| App background: Word count | 315 | 2% |
| App background: cmark-gfm parse + HTML | 177 | 1% |
| App main: WebKit IPC / JS bridge (app side) | 115 | 1% |
| everything else | 410 | 2% |

**10 MB warm: first preview → whole document (CPU across threads; code highlighting cached)** (6604 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| App background: Preprocess / HTML generation (Swift) | 1903 | 23% |
| App background: SwiftSoup HTML parse/tree | 1582 | 19% |
| WebKit main: WebKit style | 1325 | 16% |
| WebKit main: WebKit layout | 1160 | 14% |
| App main: Syntax styling (editor) | 1055 | 13% |
| App background: Word count | 387 | 5% |
| WebKit main: WebKit HTML parse | 384 | 5% |
| App background: cmark-gfm parse + HTML | 175 | 2% |
| App main: WebKit IPC / JS bridge (app side) | 111 | 1% |
| WebKit main: WebKit JS (bridge) / IPC decode | 71 | 1% |
| App main: Toolbar (AppKit + SwiftUI) | 61 | 1% |
| App main: Our code, other (Hashmark) | 35 | 0% |
| everything else | 121 | 1% |


**1 MB warm: first preview → whole document** (750 ms wall clock)

| Where | ms of CPU | % |
| --- | ---: | ---: |
| WebKit main: WebKit style | 344 | 25% |
| WebKit main: WebKit layout | 296 | 21% |
| App background: Preprocess / HTML generation (Swift) | 196 | 14% |
| App background: SwiftSoup HTML parse/tree | 177 | 13% |
| App main: Syntax styling (editor) | 107 | 8% |
| WebKit main: WebKit HTML parse | 54 | 4% |
| App background: Word count | 47 | 3% |
| WebKit main: WebKit JS (bridge) / IPC decode | 42 | 3% |
| App main: WebKit IPC / JS bridge (app side) | 39 | 3% |
| App main: Toolbar (AppKit + SwiftUI) | 21 | 1% |
| everything else | 80 | 6% |

The cold 10 MB open spends a third of its CPU running highlight.js for 4,906 code blocks in
JavaScriptCore, and another fifth on the garbage collection that causes. Warm, those blocks are
cached, and what's left is our HTML pipeline (preprocess, sanitize, SwiftSoup: 3.5 s) and
WebKit (style, layout, HTML parse: 2.9 s). The editor's syntax styling (1 s) runs on the main
thread, but in slices, so it never freezes the window.

![](perf-deep-dive/10mb-cold-whole-render-background.jpg)

![](perf-deep-dive/10mb-warm-whole-render-background.jpg)

![](perf-deep-dive/10mb-webkit-main.jpg)

### Main-thread stalls

`measure-large.sh` (median of 3 runs) finds no main-thread stall over 100 ms once a window is
up, at any size. In the profiled runs, the only stalls over 100 ms are the opens themselves:
the main thread is busy until the window appears, which the first-pixel bars cover. Under
heavy load (load average 8–9), occasional idle-time stalls of 100–210 ms appeared: creating
the next spare web view (85–190 ms of WebKit setup), and once the spare window, before that
was split into two steps.

## 2. Masking or removing work

Every speed-up made so far, labeled honestly:

| Change | Kind | What it does to the work |
| --- | --- | --- |
| SwiftSoup 2.14.5; code-block and line indexes; Live-mode decoration hash; WebKit inline predictions off | **Removes** | Fixed quadratic or repeated work |
| PDF export in parts | **Removes** (and parallelizes) | WebKit's per-page cost grew with job length; small jobs avoid it |
| Joining PDF parts by copying objects | **Removes** | No redrawing of every page |
| Reading files in one go | **Removes** | No page-by-page faulting of a mapped file |
| Export reuses the last render; diagrams replaced in place | **Removes** | No second render or page reload |
| Highlight cache | **Removes** (on repeat) | Highlighted code reused across renders and opens |
| Hover-only overflow on very large pages | **Removes** (with a visible trade) | WebKit no longer builds scroll layers for thousands of blocks |
| Lazy math | **Defers** | Math is rendered when it nears the screen; unread math is never rendered |
| Rendering when the file is read; indexes and text storage built in the background | **Moves** off the main thread, overlapped | The same CPU, in parallel with building the window |
| Staged first render (first screen, opening, whole) | **Masks** (reorders) | Extra small renders; the whole document isn't faster |
| Whole render after the window appears | **Masks** (reorders) | The same work, started 0.25 s later |
| Page handed to WebKit in pieces | **Masks** (spreads out) | The same encoding cost, in slices under 100 ms |
| Spare preview (`PreviewPool`), WebKit at launch | **Masks** (prewarms) | The same WebKit startup, before the user asks |
| Spare window (`WindowPool`) | **Masks** (prewarms) | The same ~35 ms window build, done while idle; nothing for cold launch |

## 3. Architecture options

Projected numbers are derived from the profiles above: each cost a change removes is
subtracted from that phase. They're estimates to decide on, not promises.

### A. Keep WebKit, fix the real costs

| Change | Projected effect | Effort | Risk | What users would notice |
| --- | --- | --- | --- | --- |
| The five window costs above | Warm first editor pixel −45 to −70 ms (10 MB: ~148 → ~90 ms); cold −100 to −150 ms | Small (days) | Low; the key-view loop must still work with Tab | Snappier opening; nothing else |
| Native code highlighting (a Swift tokenizer, or tree-sitter for the common languages, highlight.js only for rare ones) | Cold 10 MB: −10 s of CPU (highlight.js 6.4 s + its GC 3.9 s), whole document ~13.7 → ~6 s; 1 MB cold −0.8 s | Medium (2–3 weeks) | Colors must match today's themes; language coverage | Large documents with code complete much sooner; colors could differ slightly |
| HTML straight from cmark's tree with the allowlist applied there (SwiftSoup only for raw HTML blocks) | 10 MB: −3 s of CPU; 1 MB −0.3 s; app −4 MB | Medium (2 weeks) | Security: the sanitizer is the trust boundary; keep its tests and fuzzing | Faster full renders and edits in large files |
| Incremental preview updates (diff blocks by source hash; replace only changed blocks) | Edit in 10 MB: WebKit style and layout −2.5 s per render → tens of ms; no full-page reload | Medium (2 weeks) | Scroll position, diagram and math state across patches | Typing in huge documents updates the preview almost at once |
| Editor syntax styling computed off the main thread, applied on it | 10 MB: main-thread styling 1 s → ~0.3 s | Small–medium | Ordering with edits | Nothing (it's already sliced); less battery |
| Virtualized preview (only blocks near the view in the DOM) | Opening 10 MB: WebKit 2.9 s → ~0.1 s | Large | Find, Print, accessibility and selection need the whole DOM: the content-visibility trap again | **Not recommended**: we reverted content-visibility for exactly this |

With all but the last: cold 10 MB whole document ~13.7 s → ~4–5 s profiled, warm ~6.6 → ~3 s;
first pixels unchanged or better. WebKit's style and layout of a 29 MB page (2.5–2.9 s) remains
the floor.

### B. Hybrid: native TextKit 2 preview, WebKit only for islands

Render the preview natively (headings, prose, lists, tables, code) into an `NSTextView` on
TextKit 2, which lays out only what's on screen; use WebKit only for "islands" (Mermaid, and
math unless rendered natively), as images or embedded views.

- **Projected:** preview first pixel ~ editor first pixel (no WebKit startup or IPC); whole
  10 MB document "in" in the time to build an attributed string (~1–2 s background, after A's
  native highlighting), with layout proportional to the screen, not the document; no 29 MB
  page; cold launch −100 to −200 ms (no WebKit before the first window).
- **Find, Print, PDF, accessibility, selection:** native (`NSTextFinder`, TextKit pagination,
  NSTextView accessibility), but islands are images, so their text isn't selectable or
  searchable.
- **Effort:** large (6–10 weeks): GitHub-style rendering in attributed strings (tables, task
  lists, footnotes, alerts, images, video), the themes (today CSS) rebuilt natively, table
  editing and checkbox toggles rebuilt, copy as HTML.
- **Risks:** fidelity with GitHub's look; tables in TextKit 2 are weak; two renderers to keep
  in step (export still needs HTML).
- **Users would notice:** the same look if done well; much faster large previews; diagrams
  and math as images.

### C. Fully native

As B, plus math and diagrams without WebKit:

- **Math:** a native LaTeX typesetter (for example a SwiftMath/iosMath-style CoreText engine)
  covers common TeX but not all of KaTeX. KaTeX in headless JavaScriptCore produces HTML or
  MathML, which still needs a browser engine to draw.
- **Mermaid:** needs a DOM for text measurement and layout, so it can't run in bare
  JavaScriptCore. It would still need an offscreen WebKit view rendering to SVG/PDF images
  (as today), so "fully native" isn't possible for Mermaid.
- **Find/Print/PDF/accessibility/selection:** native, as in B; math typeset natively is
  searchable only if we add its text.
- **Effort:** very large (3–6 months); math coverage gaps would be visible.

### How others do it (public information, not measured here)

- **Typora:** Electron (Chromium) on every platform; one live WYSIWYG DOM for the whole
  document. Known to slow down on very large files.
- **MarkEdit:** a native macOS shell whose editor is CodeMirror 6 in a WKWebView. CodeMirror
  virtualizes the editor (only visible lines are in the DOM), so large files open quickly. The
  preview is an extension, not built in.
- **iA Writer:** a native text editor; its preview is HTML in WebKit with template themes.
- **Obsidian:** Electron. Its editor is CodeMirror 6 (virtualized); its reading view renders
  Markdown to DOM in sections and renders sections near the view lazily, with its own search.

Hashmark today is closest to iA Writer: a native editor with a WebKit preview. Nobody here
does a fully native preview with math and diagrams.

## 4. Recommendation and spike plan

**Do A, in this order:**
1. The five window costs. These are small and certain, and they're the costs the spare
   window masks today: projected warm first editor pixel ~148 → ~90 ms at 10 MB, cold −100 ms
   or more.
2. Native code highlighting: the biggest single CPU cost for documents with code.
3. HTML straight from cmark's tree. This is speed plus 4 MB of app size, and it fits the size
   work Steve queued.
4. Incremental preview updates for edits.
5. Editor styling off the main thread.

**Spike B in parallel**, time-boxed to two days on a branch (`spike/native-preview`), with no
switch without Todd's approval:
- Render the 10 MB audit document to an attributed string (headings, prose, lists, code with
  today's highlighting, tables as text tables) in an `NSTextView` on TextKit 2.
- Measure first pixel, the whole document in, scrolling (frame times), Find through the whole
  document, and Print/PDF of 8,000+ pages.
- Show math as images from today's KaTeX MathML, snapshotted offscreen; diagrams as today.
- Report: the numbers against today's, a screenshot comparison of a normal document against
  the WebKit preview, and a list of what doesn't carry over.

Decision point after the spike: if B's preview of a normal document is visually on par and the
10 MB numbers are an order of magnitude better, plan B as the long-term preview, with WebKit
kept for export and islands. Otherwise, A alone.
