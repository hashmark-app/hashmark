# Roadmap status (2026-11-30)

Each item is **DONE**, **PARTIAL** or **MISSING**, with the evidence: a commit, a test (file and
test name), or a check of the Release build. Tests run on every change: 216 unit tests, and 19 UI
tests on the Release build in light and dark. Order for what's left: at the end.

| # | Item | Status | Evidence | What's missing |
| --- | --- | --- | --- | --- |
| 1 | File handling: any encoding, never lose text, external edit/delete/rename | PARTIAL | Decoding of UTF-8 (BOM or not), UTF-16, Latin-1, with Windows-1252 and Mac Roman tried as well: `RendererTests.testDecodeEncodings`. Autosave in place; changes from other apps while open, checked by the live-reload self-test: append, visible edit, rewrite, atomic rename over the file, delete then recreate, and a conflict with local edits (keep mine, use disk, Undo brings mine back): `LiveReloadTests.testLiveReloadScenarios`; also `WindowIntegrationTests.testUneditedDocumentReloadsWhenChangedOnDisk`, `DocumentTests.testRevertReloadsEditor`. A file without an extension keeps its name when saved (`7d3224a`, `CLIRoundTripTests.testGitCommitWithHashmarkAsTheEditor`). | No test for a file deleted (not recreated) or renamed/moved while open (the document should follow it, or say it's gone). Saving always writes UTF-8 (`MarkdownDocument.data(ofType:)`): a Latin-1 or UTF-16 file keeps its text but changes encoding, and loses a BOM. |
| 2 | Hashmark name everywhere (bundle ids, strings, docs) | DONE | `c15a969`; `BundleNamingTests.testEveryShippedBundleIsNamedHashmark`, `testNoOldNameAnywhereInShippedInfoPlists`. Bundle ids `com.toddw.Hashmark` (+ `.Core`, `.cli`, `.QuickLook`, `.Thumbnail`). The old name appears only in `LegacyMigration.swift` (moving old settings over). | Internal names users never see still use the old prefix (`MDR_*` test variables, `mdr-` CSS classes). A decision, not a gap: whether the bundle id prefix should stay `com.toddw` now that the repo belongs to `hashmark-app`. |
| 3 | Mermaid as inert SVG | DONE | Diagrams are `<img src="data:image/svg+xml…">` (inert: no script, no loads), drawn in a locked-down hidden web view: `DiagramRenderingTests.testMermaidRendersToInertSVGImage`, `testInvalidMermaidReportsError` and `testAuthorCannotUseSVGDataImages` (in `ExtrasRenderingTests.swift`), `WindowIntegrationTests.testDiagramsDrawAfterTheFirstFrame`. | |
| 4 | One light + one dark preview theme, user .css | PARTIAL | Four built-in themes (GitHub, Academic, Typewriter, Solarized) and user themes: any `.css` in `~/Library/Application Support/Hashmark/Themes`, with an example file (`PreviewThemes.swift`; `EditorFeatureTests.testThemes`, `testSettingsAndThemesCarryOverOnce`). GitHub, Academic and Solarized follow light/dark. | Typewriter has no dark variant. The spec asks for one light and one dark theme; there are four: cut, or keep and give Typewriter a dark mode. |
| 5 | Outline sidebar, drag a heading to move its section | DONE | `SidebarViewController` heading drag type; `EditorFeatureTests.testSectionRangesIncludeSubsections`, `testMoveSectionUpAndDown`; `WindowIntegrationTests.testOutlineNavigationAndSectionMove`; `FeatureUITests.testOutlineSidebarJumpsAndQuickOpen`. | |
| 6 | Smart paste | DONE | URL onto a selection makes a link: `EditorFeatureTests.testPastingURLOntoSelectionMakesLink`. Image saved to `images/` beside the file: `testPastingScreenshotSavesImageNextToDocument`. Rich text to Markdown: `testHTMLToMarkdown`, `testRTFToMarkdown`. Spreadsheet range to table: `testPastingSpreadsheetRangeMakesTable`. CSV to table: `testPastingFilesAndCSV`. Plain text untouched: `testPlainTextPasteIsUntouched`. | Dropping (rather than pasting) a CSV goes through the same code (`EditorModes.swift`, `performDragOperation`) but no test drags one. |
| 7 | Word count + reading time | DONE | Status bar; `EditorFeatureTests.testWordCountAndReadingTime`, `testReadingTimeBoundaries`, `testReadingTimeOfTheTenMegabyteAuditDocument`, `testWordGoalSummary`; `FeatureUITests.testRenderedFeaturesAndStatusBar`. | |
| 8 | Polite first-launch "make Hashmark the default for .md" | DONE | `DefaultAppPrompt.askIfNeeded` (`AppPolish.swift`): a sheet on the first document window, once ("Use Hashmark" / "Not Now"), never when Hashmark already is the default, never in tests. | No test (it's suppressed in test runs by design). |
| 9 | Visible saved state | DONE | Status bar "Saved"/"Edited" (`DocumentWindowController.updateSavedLabel`); `FeatureUITests.testRenderedFeaturesAndStatusBar` checks "Saved". | |
| 10 | Services + Share "New Markdown note" | DONE | `NSServices` in `Info.plist` (`newMarkdownNoteFromSelection`); `SelectionService` opens an untitled document. File ▸ Share… and the toolbar Share item share the file, or the text when it is untitled. `IntegrationTests`, `ServiceRegistrationUITests` (`pbs -dump_pboard`). | A separate Share extension target was not added: the system Share menu covers it. |
| 11 | Spotlight indexing | DONE | `DocumentSpotlight` indexes each file Hashmark opens, after its first preview, with Core Spotlight (title = first heading or file name, content = plain text, 100 KB cap). `continue userActivity` opens the file. `IntegrationTests`. | No separate Spotlight importer bundle; Core Spotlight covers files Hashmark has opened. |
| 12 | Native tabs, full screen, window restore | PARTIAL | Tabs: `window.tabbingMode = .preferred` (tabbed windows compared pixel by pixel in `docs/perf-audit/tabs-*`). Full screen: View ▸ Enter Full Screen. Restore: `applicationSupportsSecureRestorableState`. | No test for any of the three; restore isn't exercised (tests turn it off). |
| 13 | Full menus + shortcuts | DONE | 12 menus (File, Edit, Find, Spelling and Grammar, Format, Heading, View, Preview Theme, Window, Help, Open Recent, Services), 81 commands, 54 with shortcuts (`MainMenu.swift`); `HashmarkUITests.testNewDocumentAndFormattingShortcuts`, `EditorFeatureTests.testCommandPaletteListsMenuCommands`. | |
| 14 | VoiceOver labels in the preview | PARTIAL | The preview is semantic HTML (headings, lists, tables, alt text); diagrams are images labelled "Diagram" with their text readable (accessibility tree, `FeatureUITests.testRenderedFeaturesAndStatusBar`); math keeps its MathML for VoiceOver (`1beb137`); the editor's accessibility value carries the whole text (perf audit). | No VoiceOver pass over the preview: "not proven" in `docs/perf-audit.md`. Needs a person with VoiceOver, then fixes. |
| 15 | Reduce Motion | DONE | The only animation Hashmark adds (the flash on blocks changed by another app) is off with Reduce Motion: `LiveReload.swift` (`accessibilityDisplayShouldReduceMotion`) and `preview.css` (`prefers-reduced-motion`). | No test. |
| 16 | Universal binary | DONE | Release build, `lipo -archs`: app, HashmarkCore, `hashmark` tool, Quick Look and thumbnail extensions all `x86_64 arm64`. | |
| 17 | Smart quotes/dashes in the preview, hanging punctuation, print/PDF margins | DONE | `CMARK_OPT_SMART` (prose only, not code): `ExtrasRenderingTests.testSmartPunctuationInProseOnly`. `hanging-punctuation: first allow-end last` (`preview.css`). Print/PDF margins at least 54 pt top and bottom (`PreviewController.swift`). | No test of the margins. |
| 18 | Review prompt only after 10 distinct days of use | DONE | `ReviewPrompt` (`requiredDays = 10`, distinct days, asked once); `EditorFeatureTests.testReviewAskedOnceAfterTenDays`. | |
| 19 | Table editing in the preview | DONE | `WindowIntegrationTests.testEditTableCellThroughPreview`, `testCellEditSurvivesARerenderWithoutAGap` (`d587152`); `FeatureUITests.testEditTableCellInPreview`. | |
| 20 | Folder mode with search across files | DONE | Files sidebar and search: `EditorFeatureTests.testScanAndSearch`, `testFolderOpenerPrefersReadme`; `FeatureUITests.testOutlineSidebarJumpsAndQuickOpen` (search finds text in another file); `hashmark .` opens a folder: `CLIRoundTripTests.testFolderOpensItsReadme`. | |
| 21 | Focus + typewriter mode | PARTIAL | Focus: `EditorFeatureTests.testFocusParagraphBlock`, `FeatureUITests.testLiveModeAndFocusMode`. Typewriter: View ▸ Typewriter Scrolling (keeps the caret line centred). | No test for typewriter scrolling. |
| 22 | Shortcuts actions, Continuity Camera, Handoff | PARTIAL | App Intents: Render Markdown to HTML, Get Outline, Get Word Count, Open in Hashmark (`HashmarkIntents`, `IntegrationTests`). The open-document `NSUserActivity` is eligible for Handoff. | Continuity Camera is still missing. |
| 23 | Local history timeline | PARTIAL | File ▸ Browse All Versions… (macOS's versions timeline, from autosave in place) and Revert to Saved. | No Hashmark history timeline of its own; no test. |
| 24 | Command palette (Shift-Cmd-P) | DONE | `EditorFeatureTests.testCommandPaletteListsMenuCommands`; `FeatureUITests.testCommandPaletteRunsCommands` (Shift-Cmd-P, runs Bold). | |

**Math: twice the rendering work.** KaTeX's HTML layout (`1beb137`) takes about twice as long to
render every expression of the 10 MB audit document (22.6 → 44.2 s in a whole-document scroll).
On screen it doesn't matter (math renders as it nears the screen; scrolling is unchanged). It
does matter for Export as PDF and Print, which render every expression: on the 10 MB document,
export went from 21.6 to 27.6 s (the bar is 30 s) and print from 37.1 to 43.7 s
(`scripts/measure-export.sh`, Release, load 1.5). A PDF doesn't need the MathML kept for
VoiceOver. Export and print ask KaTeX for HTML only on math the preview has not rendered
yet; math already in the page keeps its MathML, because dropping it changes pagination.
A large export prints on six web views instead of four.

## Order for what's left

1. **File handling (item 1).** Never losing text comes first: tests for a file deleted or
   renamed while open, and saving in the encoding the file was read in.
2. **Export and print math cost.** Export and print ask KaTeX for HTML only on math the
   preview has not rendered yet, and a large export uses six web views.
   `scripts/measure-export.sh` checks the 30 s bar with margin.
3. **VoiceOver pass over the preview (14).** A person with VoiceOver, then the fixes it finds.
4. **Small gaps with existing features:** tests for tabs, full screen and window restore (12),
   typewriter scrolling (21), print margins (17) and a dropped CSV (6); a dark Typewriter theme,
   or a decision to keep two themes (4).
5. **Services "New Markdown note" and a Share extension (10).**
6. **Continuity Camera (22).** Small: the editor accepts a photo or scan from an iPhone and saves
   it to `images/` like a pasted image.
7. **Shortcuts actions and Handoff (22).**
8. **Spotlight importer (11).** Only if plain-text indexing isn't enough.
9. **Hashmark's own history timeline (23).** The largest; macOS's versions browser covers the
   need meanwhile.
