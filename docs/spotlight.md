# Spotlight: decision record

**Decision (Dec 11, 2026): Spotlight support for Musterbook metadata is dropped for now.**

## What we tried

Hashmark already indexes the files it opens with Core Spotlight (`DocumentSpotlight`), which is
unchanged. The goal here was to put Musterbook front matter (title, tags, agent, kind and so on) into
the Spotlight index for Markdown files on disk, so they could be found by those fields without
being opened first.

1. **Spotlight import extension** (`HashmarkSpotlight.appex`, a `CSImportExtension` for
   `net.daringfireball.markdown`). On macOS 27.2.1 `mdimport -m` launched it and then failed with
   `NSCocoaErrorDomain Code=4099`, and `update(_:forFileAt:)` never ran. Apple's reference says
   these extensions "don't provide functionality in macOS."
2. **Legacy importer** (`HashmarkMarkdown.mdimporter`, a CFPlugIn in
   `Hashmark.app/Contents/Library/Spotlight`, with a `schema.xml` for the custom
   `com_toddw_hashmark_*` attributes). `mdimport -L` listed it and `mdimport -A` showed the schema
   was registered.

## What we found on macOS 27.2.1

- `mdimport -t -d2 file.md` names `HashmarkMarkdown.mdimporter` for `net.daringfireball.markdown`,
  but returns only the file-system attributes. After `mdimport -i`, `mdls` shows no title,
  keywords, authors, description or custom attributes, and the text content is the raw file.
- The importer itself works: loaded directly through CFPlugIn, it returns the right attributes.
- The same kind of importer was applied by Spotlight when it claimed a type no system importer
  claims (`com.microsoft.windows-executable`).
- `.md` conforms to `public.plain-text`, which Apple's `RichText.mdimporter` claims. For Markdown,
  RichText keeps the content and Spotlight discards a third-party importer's output.

So nothing Hashmark can ship fixes this; it would take a macOS change. The extension, the importer,
the `SpotlightMetadata` mapping and their tests were removed from the branch.
