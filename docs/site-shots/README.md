# Website screenshots

Light and dark pairs of the same view, all of one sample document:
[`sample/README.md`](sample/README.md), a README for a small (fictional) Swift library with
headings, a list, a table, code, a task list, math, a Mermaid diagram and a callout. Retina
(2x) PNGs; no names, paths or desktop in any of them. To make them again:
`scripts/site-shots.sh`.

| File | Pixels | What it shows |
| --- | --- | --- |
| `hero-light.png` | 2400 × 1600 | The main window (1200 × 800 points) in Split view with the toolbar: the editor on the left, the preview on the right with the math and the diagram drawn. Light appearance. |
| `hero-dark.png` | 2400 × 1600 | The same in the dark appearance. |
| `cat-light.png` | 1422 × 1840 | `hashmark cat README.md` in a light terminal (Terminal's Basic colors), 84 columns. |
| `cat-dark.png` | 1422 × 1840 | The same in a dark terminal (Terminal's Pro colors). |

How they're made:

- **hero**: `HashmarkUITests/SiteShotsUITests.swift` (`testHero`) runs the Release app with the
  appearance set (`MDR_APPEARANCE`), waits until the diagram is drawn, and keeps a screenshot of
  the window alone (no shadow, desktop, Dock or menu bar). The sample is opened from a folder
  named `Hashmark`; only the file name shows, in the title bar.
- **cat**: the tool's real output (its exact ANSI bytes) drawn by `scripts/render-terminal.swift`
  with Terminal's own Basic and Pro colors, the terminal's content area only. They're drawn
  rather than screen-captured because capturing real Terminal windows in set colors means
  importing Terminal profiles into the Mac's Terminal settings.

Not here yet: **Quick Look** (Finder's space bar) **and the Finder thumbnail**. On the Mac these
were made on, macOS doesn't use Hashmark's Quick Look and thumbnail extensions from a local,
ad-hoc-signed build (both show the file as plain text). The capture itself is ready:
`SiteShotsUITests.testQuickLook` opens the real Quick Look panel for the sample from inside
Hashmark, in light and dark.
