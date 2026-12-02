# Quick Look and thumbnail extensions: why they didn't run, and how to check them

## Symptom

On the development Mac, Finder never showed Hashmark's thumbnails or Quick Look previews for
Markdown files: thumbnails failed (`QLThumbnailGenerator`: error 102) and previews showed the
file as plain text.

## Root cause (2026-11-30)

The extensions run in the App Sandbox. Each one's container
(`~/Library/Containers/com.toddw.Hashmark.Thumbnail`, `…QuickLook`) was created by an earlier
build and belongs to that build's code signature. When a binary with a different signature
starts, `secinitd` (which sets the sandbox up before any of the extension's code runs) shows a
consent prompt and waits for the person to allow it to use the existing container. The
extension stays there, in `_libsecinit_appsandbox`, until someone answers:

- extension: `_libsecinit_initializer → _libsecinit_appsandbox → _xpc_pipe_routine → mach_msg`
  (sampled after 75 s; its only log line is `(libsystem_secinit.dylib) AppSandbox`);
- `secinitd`: `-[AppSandboxRequest appsandboxContainerSync:] →
  -[AppSandboxRequest displaySharingConsentPrompt:] → CFUserNotificationReceiveResponse`, on a
  queue named `com.toddw.Hashmark.Thumbnail` (and one for the UI test runner,
  `com.toddw.HashmarkUITests.xctrunner`).

Ad-hoc signing (the default for local builds, see `Config/Signing.xcconfig`) gives every build a
new signature, so every rebuild needed the prompt answered again; unanswered, the extensions
never ran. With the team signature (`Config/Signing.local.xcconfig`, git-ignored), the
signature stays the same from build to build: the prompt should need answering once.

Not the cause, though it looked like it: duplicate registrations of old builds (each DerivedData
folder registers its own copy of the extensions; `pluginkit -m -A -D -v -i
com.toddw.Hashmark.Thumbnail` lists them, `pluginkit -r` and `lsregister -u` remove stale ones),
and the extensions' enable switch (System Settings ▸ General ▸ Login Items & Extensions ▸ Quick
Look; `pluginkit -e use|default`).

## Checking them

- `qlmanage -t` and `qlmanage -p` without `-x` work in their own process with the old generator
  plug-ins only: they never use app extensions. Use `-x` (quicklookd), Finder, or
  `QLThumbnailGenerator`.
- Both extensions log each request:
  `log stream --predicate 'subsystem BEGINSWITH "com.toddw.Hashmark"'` shows "provider started",
  "thumbnail requested", "page drawn" / "preview requested".
- A launch that hangs before that: `sample <pid>` of the extension; a stack in
  `_libsecinit_appsandbox` means the sandbox is waiting (see above).

## iOS

The iPhone and iPad reader embeds its own preview and thumbnail extensions
(`HashmarkiOSQuickLook`, `HashmarkiOSThumbnail`). Each claims `net.daringfireball.markdown`
only, not `public.plain-text`, so a `.txt` file keeps the system thumbnail. The app does
not export another Markdown type. Files uses the thumbnail extension for `.md` and
`.markdown`. Both draw with `IOSQuickLookPage`, the reader's renderer and CSS. A preview follows the
system's light or dark appearance; a thumbnail is always light, like the Mac's, because Files
keeps a thumbnail when the appearance changes.

A thumbnail is the first 2,000 characters of the file. A preview is the first 32,000 characters
(64 KB read at most), with at most eight equations. The rest of a long file is not rendered into
the extension.

The thumbnail extension reads at most 8 KB of a file (`IOSQuickLookPage.markdownStart`, cut at a
character boundary and decoded like the reader). On a 1 MB note, alone in a fresh extension
process, it peaked at 16.1 MB (`ThumbnailMemoryTests.testOneMegabyteNoteInTheThumbnailExtension`,
iPhone 15 Pro Max simulator, iOS 17.0). Drawing all seven notes of a Files folder in one process
peaked at 23.9 MB. The simulator doesn't report the jetsam cap (`limit_bytes_remaining` is 0);
the published cap for a thumbnail extension is about 32 MB.

Quick Look in Files (long press ▸ Quick Look) shows `.md` in the system's own text viewer on
iOS 17.0: the preview extension is never started (no "provider started" line). A tap on a note
opens it in Hashmark. The preview extension stays built and tested for hosts that do ask for it.
Each extension logs its footprint after the page is built:

`log stream --predicate 'subsystem == "com.toddw.Hashmark.Thumbnail" OR subsystem == "com.toddw.Hashmark.QuickLook"'`
