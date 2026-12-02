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
`.markdown`. Both draw with `IOSQuickLookPage`, the reader's renderer and CSS, light and dark.

A thumbnail is the first 2,000 characters of the file. A preview is the first 64 KB, and at
most eight equations. The rest of a long file is not rendered into the extension.

On a 1 MB file the thumbnail extension peaked at 23.6 MB when it rendered the first 8,000
characters (`footprint`, iPhone 15 Pro Max simulator). Drawing several notes in that same
process peaked at 43.3 MB. The published jetsam cap for an iOS thumbnail extension is about
32 MB, and this simulator does not report its own cap (`limit_bytes_remaining` is 0), so the
prefix is 2,000 characters. Files on this simulator does not start the preview extension for
`.md`; it shows its own text viewer. The same page builder, on the first 64 KB of that 1 MB
file, peaked at 35.7 MB in a simulator process. The published cap for a preview extension is
about 100 MB. Each extension logs its footprint after the page is built:

`log stream --predicate 'subsystem == "com.toddw.Hashmark.Thumbnail" OR subsystem == "com.toddw.Hashmark.QuickLook"'`
