# Spotlight

Hashmark puts Markdown files into Spotlight two ways.

## Files Hashmark has opened (works today)

`DocumentSpotlight` (Hashmark/App) indexes each file Hashmark opens with Core Spotlight: title
(first heading or file name), text, and a `continue userActivity` that reopens the file.

## Files on disk: `HashmarkSpotlight` (Spotlight import extension)

`HashmarkSpotlight.appex` is a `CSImportExtension` for `net.daringfireball.markdown`. It maps
front matter (Almanac memory, skill, routine and plan files, or any `.md`) with
`SpotlightMetadata` (HashmarkCore):

| Front matter | Spotlight attribute |
| --- | --- |
| `title`, else `name`, else the first heading | `title`, `displayName` |
| body without the front matter (100 KB cap) | `textContent` |
| `tags` | `keywords` |
| `agent` | `authorNames` |
| `description` | `contentDescription` |
| `created` / `updated` (ISO 8601; a bare date is that local day) | `contentCreationDate` / `contentModificationDate` |
| `kind`, `skill`, `confidence` | `com_toddw_hashmark_kind`, `…_skill`, `…_confidence` (searchable by default) |
| `source`, `last_source` | `com_toddw_hashmark_source`, `…_last_source` (searchable, not by default) |
| `schema`, `enabled` | `com_toddw_hashmark_schema` (number), `…_enabled` (bool); not searchable |

Search priority is title, tags (`keywords`), kind, agent (`authorNames`), then `updated` as a
date range (`contentModificationDate`).

### Status on macOS 27.2.1: macOS does not call it

Checked without opening windows (Debug and Release builds, both registered; `pluginkit -m -p
com.apple.spotlight.import` and `mdimport -e` list `com.toddw.Hashmark.Spotlight`):

- `mdimport -t -d2 file.md` and real indexing (`mdimport -i`) use
  `/System/Library/Spotlight/RichText.mdimporter`, which claims `public.plain-text`; `.md`
  (`net.daringfireball.markdown`) reaches it by conformance. `mdls` shows no title, keywords,
  authors or `com_toddw_hashmark_*` attributes, and the extension's log stays silent.
- `mdimport -m -y net.daringfireball.markdown -u file:///…` launches the extension, then fails
  with `Failed to setup a new session for extension … NSCocoaErrorDomain Code=4099`;
  `update(_:forFileAt:)` never runs.
- Apple's `CSImportExtension` reference now says: "Spotlight File Import extensions don't
  provide functionality in macOS. To make custom files available to Spotlight in macOS, create a
  Spotlight importer plugin." Developer Forums thread 786976 reports the same.

To index files on disk with these attributes, Hashmark needs a legacy Spotlight importer: a
`.mdimporter` CFPlugIn bundle (`GetMetadataForURL`) in `Hashmark.app/Contents/Library/Spotlight`,
claiming `net.daringfireball.markdown` (more specific than RichText's `public.plain-text`), with a
`schema.xml` that declares the `com_toddw_hashmark_*` attributes. It can call the same
`SpotlightMetadata` mapping. Whether that importer wins over RichText for `.md` has to be checked
the same way (`mdimport -t -d2`, `mdls`).
