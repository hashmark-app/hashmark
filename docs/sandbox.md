# Mac App Sandbox

The Mac app ships in the App Store, so it is sandboxed. `Hashmark/Resources/Hashmark.entitlements`
was an empty dictionary; App Store Connect rejects an unsandboxed Mac app. The keys below are
the whole of the app's sandbox. Release builds (and the App Store archive) use `Hashmark.entitlements`. Debug builds use
`Hashmark-Debug.entitlements`: the same keys plus two that only the tests need (below). The
direct download (the Direct configuration) is the one copy of the app that isn't sandboxed; see
[The `hashmark` command](#the-hashmark-command-and-hashmark-mcp).

## Entitlements

| Key | Why |
| --- | --- |
| `com.apple.security.app-sandbox` | Required. Without it the upload is rejected. |
| `com.apple.security.files.user-selected.read-write` | Open, Save, Save As, Export as PDF, Export as HTML, and files handed over by Finder, Spotlight, and Shortcuts. Read-only would make Save fail. |
| `com.apple.security.files.bookmarks.app-scope` | A user-selected file is readable for this launch only. Window restore and Open Recent need a security-scoped bookmark (`SandboxAccess`). The document's folder is bookmarked too, so `images/` and `videos/` beside the file stay writable. |
| `com.apple.security.print` | File ▸ Print. Without it the sandbox blocks the print system and the print panel never opens (`HashmarkUITests.testEditPreviewTaskToggleUndoSaveAndPrint`). |
| `com.apple.security.network.client` | WebKit's content process checks this entitlement before it starts, the same reason the thumbnail extension has it. It is also what *View ▸ Load Remote Images & Video* uses. The preview CSP still blocks script, frames, and connections; remote images load only when that menu is on. |
| `com.apple.security.network.server` | Incoming only. The preview security tests bind `RecordingHTTPServer` on 127.0.0.1; without this key its port stays 0 and those tests cannot run in the sandboxed host. The shipping app never calls `NWListener`. App Review may ask this to be Debug-only; it is on in both configurations because the entitlements file is one file. |
| `com.apple.security.application-groups` | Shares the Show Front Matter preference with the Quick Look extension via `UserDefaults(suiteName:)`. The group identifier is `$(TeamIdentifierPrefix)com.toddw.Hashmark`; ad-hoc builds without a team prefix fall back to `UserDefaults.standard`. |

Not included, and why:

- No temporary exception (`com.apple.security.temporary-exception.files.*`). Those are what App Review rejects, and they would make the App Store text untrue.
- No `files.downloads`, and no `files.user-selected.read-only` only. Save needs read-write.
- No `files.bookmarks.document-scope`. Images are stored beside the file, not inside a package, so the folder bookmark is the matching scope.
- `com.apple.security.files.user-selected.executable` is absent (defaults off). Hashmark does not launch user-selected tools.

Quick Look and the thumbnail extension have their own sandbox entitlements (read-only file access). Quick Look also has the app group above, for Show Front Matter.

## Document types and Services in 1.2

Markdown is registered as an Editor document type. The 1.2 Import registration uses the Viewer role
and `LSHandlerRank = None` for PDF, DOCX, EPUB, RTF, RTFD, HTML, WebArchive, and images. Finder
can offer Hashmark in **Open With** while preserving the default app for those formats. The existing
user-selected file entitlement covers the chosen source. Conversion and OCR run on the Mac. Each
result opens in an unsaved Markdown tab, and Save lets the user choose its destination.

Legacy Word (`.doc`) support is unverified. The sandbox spike needs real Word 97–2003 files,
including corrupt and password-protected samples, before support can be promised.

The three selection Services receive text on a request-specific pasteboard. Copy as Rich Text
and Convert to Markdown write to the general clipboard. New Markdown Note from Selection opens
a document. These requests and document import need no new entitlements.

Convert to Markdown does not declare `NSReturnTypes`. That key makes AppKit hide the service
where the selection is not editable (a web page in Safari), but the default behaviour is
clipboard-only and in-place replacement was only best-effort. Omitting the key keeps the
service available for any selected text. The service writes Markdown to the general clipboard
and does not replace the selection.

## Debug builds and tests

`Hashmark-Debug.entitlements` adds, for Debug only:

- `network.server`: the preview security tests run a local HTTP server on 127.0.0.1 inside the
  test host (the app) to prove the preview makes no request it shouldn't.
- `temporary-exception.files.home-relative-path.read-write` for
  `~/Library/Containers/com.toddw.HashmarkUITests.xctrunner/Data/tmp/` only: the UI tests hand
  the app a document by path (`MDR_OPEN_FILE`) from the test runner's temp folder, and a path is
  not a grant. Nothing else is opened up, and the App Store app doesn't have it.

`SandboxFolderAccessUITests` opens a note from the runner's Documents folder (outside that
exception) through Launch Services, the way Finder does, so the app gets the file and not its
folder, and checks Allow Folder Access… end to end. The unit tests run inside the sandboxed app.
The 10 MB audit document is made at build time (`scripts/make-audit-doc.py` cannot run inside
the sandbox). The tests that drive the `hashmark` ↔ app channel skip under the sandbox (below).

## What the sandbox changes in the app

**A file, not its folder.** Opening a document (Open panel, Finder, Open Recent, Spotlight,
Shortcuts) grants that file. Its folder is not granted, and these need it: images and videos
beside the document in the preview, the Files sidebar and search across files, and pasting or
dropping an image (saved to `images/` beside the document). When a document points at local
files, or the Files sidebar is showing, and the folder isn't accessible, the status bar shows
**Allow Folder Access…**. It opens an Open panel on that folder; choosing it (or a folder
above it) grants it, and the grant is kept. Pasting or dropping an image asks the same way
before saving. File ▸ Open Folder… is already a grant.

**Remembered access.** `SandboxAccess` keeps app-scoped bookmarks: for each opened file, its
folder when the folder is accessible, and every folder granted with Allow Folder Access… or Open
Folder…. Bookmarks are made two seconds after a window opens, not while it opens, and a save in
place doesn't make one. A read that the sandbox refuses (window restore, Open Recent without a
fresh grant) starts the bookmark for the file or any folder above it and reads again.

**Unchanged:** Save and Save As (NSDocument), live reload (the open file's grant covers
in-place writes, atomic saves and delete + recreate), Export as PDF and HTML (save panels),
Print, Services (pasteboard text), Spotlight indexing, Shortcuts (Shortcuts hands over a
security-scoped URL), and the Quick Look and thumbnail extensions (sandboxed on their own).

## The `hashmark` command and `hashmark mcp`

Not in the App Store app (decided for 1.0). App Store review requires every program in the app
to be sandboxed, and a sandboxed command started from Terminal, git or an MCP client can't read
the files it's given. Release builds don't embed `Contents/Helpers/hashmark`
(`HASHMARK_EMBED_CLI`), and Hashmark ▸ Get the Command Line Tool… opens
[hashmarkmd.com/cli](https://hashmarkmd.com/cli), the small launcher script.

**The direct download** carries the full command. It is the `Direct` configuration in
`project.yml`: Release, plus the embedded tool and the app's listener for it
(`HASHMARK_DIRECT`), signed with Developer ID and notarized by `scripts/release-direct.sh`, and
installed from GitHub Releases or with `brew install --cask shipyard-media/tap/hashmark`.

| | App Store (`Release`) | Direct download (`Direct`) |
| --- | --- | --- |
| App entitlements | `Hashmark.entitlements` (the sandbox keys above) | `Hashmark-Direct.entitlements`: none, so no sandbox |
| Hardened runtime | On | On, with no exceptions |
| Quick Look and thumbnail extensions | Sandboxed | Sandboxed (the same entitlements) |
| `Contents/Helpers/hashmark` | Not included | Included (hardened runtime, not sandboxed) |
| Hashmark ▸ … Command Line Tool… | Get: opens hashmarkmd.com/cli | Install: links `/usr/local/bin/hashmark` to the embedded tool |

Unsandboxed, the app opens any path the tool names, so `hashmark file.md`, `--wait`, piped input
and the MCP tools `export_pdf` and `open_in_hashmark` all work. The preview's protections
(README, Security model) don't depend on the app's sandbox, and WebKit's content processes keep
their own sandbox. The two copies share the bundle id `com.toddw.Hashmark`; install
one or the other.

Debug builds embed the tool too, but stay sandboxed. Its commands that only read and render
(`cat`, `headings`, `stats`, `html`, and the MCP tools that render, validate or write HTML) work
from Terminal. The ones that ask the app don't work with the sandboxed Debug app: a path the tool
names isn't a grant, and a sandboxed app can't reply over distributed notifications with a
userInfo dictionary. `CLIRoundTripTests` and the app side of `MCPEndToEndTests` skip under the
sandbox. To run them, give the Debug app the direct download's entitlements:

```sh
xcodebuild test -project Hashmark.xcodeproj -scheme Hashmark -destination 'platform=macOS' \
  -derivedDataPath build/unsandboxed-dd \
  -only-testing:HashmarkTests/CLIRoundTripTests -only-testing:HashmarkTests/MCPEndToEndTests \
  CODE_SIGN_ENTITLEMENTS="$PWD/Hashmark/Resources/Hashmark-Direct.entitlements"
```

## Not yet verified by hand

Window restore across a real quit and relaunch, Open Recent from the menu, a click on a Spotlight
result, and a run of the Shortcuts actions in the Shortcuts app, each with a file outside the
app's container. The code paths are covered by unit tests; the system flows are not.
