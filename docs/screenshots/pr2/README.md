# Hashmark 1.2 (PR #2): end-to-end screenshots

Captured in CI by `HashmarkTests/EndToEndTests.swift`, inside the built app, in the light and
the dark appearance. Each run also uploads them as the `screenshots-<head sha>` artifact.

These files come from CI run
[48916434484](https://github.com/shipyard-media/hashmark/actions/runs/48916434484) on
`bfec568484704caa03f6c548f33f887130866a57` (macOS 27.0.1, Xcode 27.2). For a pull request,
GitHub tests its merge of the head into `main`. The commit that adds this folder changes no code.

The band at the top of each window is where the toolbar sits. The window frame draws the toolbar,
and the views' snapshot can't include it. The menus and the Services menu are drawn by the system,
so they aren't captured; the tests check their items instead.
