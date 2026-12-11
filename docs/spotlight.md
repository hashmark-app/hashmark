# Spotlight

Hashmark puts Markdown files into Spotlight two ways.

## Files Hashmark has opened (works today)

`DocumentSpotlight` (Hashmark/App) indexes each file Hashmark opens with Core Spotlight: title
(first heading or file name), text, and a `continue userActivity` that reopens the file.

## Files on disk: `HashmarkMarkdown.mdimporter` (legacy Spotlight importer)

`Hashmark.app/Contents/Library/Spotlight/HashmarkMarkdown.mdimporter` is an old-style `MDImporter`
CFPlugIn bundle (`HashmarkMarkdownImporter/`; C factory in `mdimporter.c`, mapping in
`ImportMarkdown.swift`, which calls `SpotlightMetadata.importerAttributes` from HashmarkCore). It
claims `net.daringfireball.markdown` and ships a `schema.xml` declaring the `com_toddw_hashmark_*`
attributes. It replaces the `HashmarkSpotlight` `CSImportExtension`, which macOS never calls (below).

| Front matter | Spotlight attribute |
| --- | --- |
| `title`, else `name`, else the first heading | `kMDItemTitle`, `kMDItemDisplayName` |
| body without the front matter (100 KB cap) | `kMDItemTextContent` |
| `tags` | `kMDItemKeywords` |
| `agent` | `kMDItemAuthors` |
| `description` | `kMDItemDescription` |
| `created` / `updated` (ISO 8601; a bare date is that local day) | `kMDItemContentCreationDate` / `kMDItemContentModificationDate` |
| `kind`, `skill`, `confidence` | `com_toddw_hashmark_kind`, `…_skill`, `…_confidence` |
| `source`, `last_source` | `com_toddw_hashmark_source`, `…_last_source` |
| `schema`, `enabled` | `com_toddw_hashmark_schema` (number), `…_enabled` (bool) |

The Markdown UTIs Hashmark declares are all `net.daringfireball.markdown` (Hashmark has no UTI of
its own; `.markdown`, `.mdown` and the rest resolve to it), so that is the one type claimed.

### Status on macOS 27.2.1: Spotlight picks the importer and then ignores its output

Checked without opening windows (Debug build; `mdimport -L` lists the bundle and `mdimport -A`
lists the seven `com_toddw_hashmark_*` attributes, so the bundle and its `schema.xml` are
registered):

- `mdimport -t -d2 file.md` reports `of type 'net.daringfireball.markdown' with plugIn
  …/HashmarkMarkdown.mdimporter` and `29 attributes returned`: only the file-system attributes.
  There is no title, keywords, authors or custom attribute, and `kMDItemTextContent` is the whole
  file with its front matter, which is what Spotlight's plain-text path produces, not what the
  importer returns. After `mdimport -i`, `mdls` shows `(null)` for `kMDItemTitle`,
  `kMDItemKeywords`, `kMDItemAuthors`, `kMDItemDescription` and `com_toddw_hashmark_kind`.
- The importer is not at fault. Loaded in a test program through CFPlugIn, it returns the right
  attributes (12 for the Almanac memory fixture), and a 20-line C-only importer that just sets
  `kMDItemTitle` behaves the same way for Markdown (not applied).
- The mechanism itself works on this Mac: the same C-only importer, claiming
  `com.microsoft.windows-executable` (a type no system importer claims), is run by `mdworker` and its
  `kMDItemTitle` shows up in `mdimport -t -d2`.
- So the cause is priority, not loading: `net.daringfireball.markdown` conforms to
  `public.plain-text`, and `/System/Library/Spotlight/RichText.mdimporter` (on the sealed system
  volume) claims `public.plain-text`. For types under it, Spotlight keeps using Apple's importer for
  the content and drops a third-party importer's attributes. Eclectic Light has reached the same
  conclusion ("those bundled in macOS take priority").

What would change that:

1. Apple letting a more specific importer override the system one for a type below
   `public.plain-text`. Nothing in Hashmark can do that. Retest on each macOS release with
   `mdimport -t -d2 file.md`; the importer is already in place.
2. A type of Hashmark's own that does not conform to `public.plain-text`. UTIs are matched by file
   extension or name, not by content, so this would apply to every `.md`, and every other app's
   Markdown handling would change with it. Not recommended.
3. Metadata that does not depend on an importer: Hashmark writing `com.apple.metadata:kMDItem*`
   extended attributes into the files (invasive: it edits the user's files and breaks sync),
   or Core Spotlight items for the files Hashmark has indexed (the first section; those are found
   by Spotlight search but are not file attributes in `mdls`).

### App Store build

The importer is embedded only where `HASHMARK_EMBED_SPOTLIGHT` is `YES` (Debug and Direct), the same
way as the command line tool (`HASHMARK_EMBED_CLI`). The App Store app (Release) does not contain
it. Reason: on macOS 27.2.1 it does nothing for `.md`, and whether App Store validation accepts a
legacy CFPlugIn in `Contents/Library/Spotlight` of a sandboxed app cannot be checked without
uploading a build (forum reports say a signed importer is accepted; I found no Apple statement).
Flip `HASHMARK_EMBED_SPOTLIGHT` to `YES` for Release when a macOS release starts applying it.

### Superseded: `HashmarkSpotlight` (`CSImportExtension`)

macOS does not call a Spotlight import extension: Apple's `CSImportExtension` reference says
"Spotlight File Import extensions don't provide functionality in macOS. To make custom files
available to Spotlight in macOS, create a Spotlight importer plugin." On 27.2.1 `mdimport -m` launches
the extension and fails with `NSCocoaErrorDomain Code=4099`; `mdimport -t` used RichText. The target
was removed in favour of the importer above.
