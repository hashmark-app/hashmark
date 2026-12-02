# Mac App Sandbox

The Mac app ships in the App Store, so it is sandboxed. `Hashmark/Resources/Hashmark.entitlements`
was an empty dictionary; App Store Connect rejects an unsandboxed Mac app. The keys below are
the whole of the app's sandbox. `project.yml` and `project.pbxproj` were not edited: the app
target already points `CODE_SIGN_ENTITLEMENTS` at that file.

## Entitlements

| Key | Why |
| --- | --- |
| `com.apple.security.app-sandbox` | Required. Without it the upload is rejected. |
| `com.apple.security.files.user-selected.read-write` | Open, Save, Save As, Export as PDF, Export as HTML, and files handed over by Finder, Spotlight, Shortcuts, and Services. Read-only would make Save fail. |
| `com.apple.security.files.bookmarks.app-scope` | A user-selected file is readable for this launch only. Window restore and Open Recent need a security-scoped bookmark (`SandboxAccess`). The document's folder is bookmarked too, so `images/` and `videos/` beside the file stay writable. |
| `com.apple.security.network.client` | WebKit's content process checks this entitlement before it starts, the same reason the thumbnail extension has it. It is also what *View ▸ Load Remote Images & Video* uses. The preview CSP still blocks script, frames, and connections; remote images load only when that menu is on. |
| `com.apple.security.network.server` | Incoming only. The preview security tests bind `RecordingHTTPServer` on 127.0.0.1; without this key its port stays 0 and those tests cannot run in the sandboxed host. The shipping app never calls `NWListener`. App Review may ask this to be Debug-only; it is on in both configurations because the entitlements file is one file. |

Not included, and why:

- No temporary exception (`com.apple.security.temporary-exception.files.*`). Those are what App Review rejects, and they would make the App Store text untrue.
- No `files.downloads`, and no `files.user-selected.read-only` only. Save needs read-write.
- No `files.bookmarks.document-scope`. Images are stored beside the file, not inside a package, so the folder bookmark is the matching scope.
- `com.apple.security.files.user-selected.executable` is absent (defaults off). Hashmark does not launch user-selected tools.

Quick Look and the thumbnail extension already had their own sandbox entitlements. Those files were not changed.

## What the sandbox changes in the app

`SandboxAccess` stores an app-scoped bookmark when a document's window is made, and again on save. `read(from:ofType:)` starts that bookmark before reading, which is the path window restore and Open Recent take. Pasting an image calls `MediaImporter.save`, which starts the folder bookmark before creating `images/`.

A path in `MDR_OPEN_FILE` is not a sandbox grant. UI tests and `scripts/perf-audit.sh` that open a temp file by environment variable fail under the sandbox until they hand the app a real security-scoped bookmark. That is recorded in `build/sandbox/`, not hidden with a temporary exception.

## The bundled `hashmark` CLI and `hashmark mcp`

`hashmark` lives at `Hashmark.app/Contents/Helpers/hashmark`. App Store review requires every executable in the bundle to be sandboxed. A sandboxed command started from Terminal does not receive the files the shell can see: argument paths, `hashmark cat`, `hashmark mcp` reading a path, and `export_pdf` writing an arbitrary output path all fail with "Operation not permitted". Standard input still works, because it is a pipe, not a path. `open` of a path fails in the tool's own existence check before the app is asked. Install Command Line Tool still creates `/usr/local/bin/hashmark` as a symlink; the administrator prompt is AppleScript, which the sandbox allows, but the tool it points at is the sandboxed one.

A sandboxed tool needs its own entitlements file, which the HashmarkCLI target does not have. Adding one is a new file, and pointing the target at it is a `project.yml` change (`CODE_SIGN_ENTITLEMENTS`), then `xcodegen generate`. That was not done: a key cannot live only in an entitlements file the target does not reference, and `project.yml` was left for Claude. The file the tool needs is:

```xml
<key>com.apple.security.app-sandbox</key><true/>
<key>com.apple.security.inherit</key><true/>
```

`inherit` applies only when the app launches the tool as a child. It does not apply to Terminal, git's `core.editor`, or an MCP client. Wiring that file needs `CODE_SIGN_ENTITLEMENTS` on the HashmarkCLI target in `project.yml`, then `xcodegen generate`. That was not done here: the instruction was not to edit `project.yml` unless a key cannot live in the entitlements file. This key cannot. Claude should add that one line and regenerate the project.

### What was measured

Measured on this build: `codesign -d --entitlements` on `Contents/Helpers/hashmark` has no sandbox key. `hashmark cat` of a file on the Desktop printed the file (`build/sandbox/flows/cli-cat.out`). A pipe into `hashmark cat` also printed (`cli-stdin.out`). That is the unsandboxed tool. Review will reject the bundle once they look at the helper. The three options below are what to do next, assuming the tool is then sandboxed, which is the requirement. None of them is implemented as a behavior change.

### Option A — Keep the tool in the bundle, sandboxed with `inherit`, and narrow the README

The app launches nothing today; Terminal, git, and MCP clients launch the symlink. After the project line, those launches are sandboxed and cannot read or write arbitrary paths. Stdin still works (`curl … | hashmark` opens an untitled document, because the tool writes the pipe into its own temp spool and the app reads that). `hashmark` with no path still brings the app forward. `hashmark cat file.md`, `hashmark --json headings file.md`, and `hashmark mcp` tools that take a path do not.

Tradeoff: the App Store text stays true (every executable sandboxed, no temporary exception). The README's `hashmark README.md`, git `core.editor`, and path-based MCP tools become false and have to be cut or rewritten to "opens the app; files are chosen in the app". Install Command Line Tool stays, and its menu text has to say what no longer works.

### Option B — Ship the tool only inside the app, and have the app spawn it

Same entitlements as A. The app, which holds the bookmarks, launches `hashmark` with `posix_spawn` so `inherit` applies, and passes the paths it already has access to. Terminal users do not get a working `hashmark file.md`. MCP clients cannot spawn it usefully either, unless they talk to the app and the app spawns the tool.

Tradeoff: review is clean. The command-line story in the README is no longer true for Terminal or MCP. This is the option if the CLI is only a helper the app itself runs.

### Option C — Take the CLI and MCP server out of the App Store build

The Mac App Store app has no `Contents/Helpers/hashmark`. A Developer ID build, outside the store, ships the tool unsandboxed (or with a temporary exception that review would reject). The store listing does not mention `hashmark`, `hashmark mcp`, or Install Command Line Tool.

Tradeoff: the store app's text stays true because it does not claim the command. People who want the terminal tool install a second, notarized build. Two builds to keep in sync. This is the only option that keeps `hashmark file.md` and `hashmark mcp` working as the README describes them today.

### Recommendation

Option A for the store build, with the README and the Install Command Line Tool alert rewritten to the sandbox's real limits: the command opens the app and accepts a pipe; it does not read or write paths the person did not open in the app. Option C if Todd wants `hashmark mcp` and `hashmark file.md` to keep working — those cannot be true of a sandboxed executable started from Terminal, and a temporary exception to make them true is what review rejects.

Do not add `com.apple.security.inherit` without the project line: an entitlements file the target does not reference is not signed into the tool.
