# Hashmark 1.2 (PR #2): end-to-end screenshots

Captured in CI by `HashmarkTests/EndToEndTests.swift`, inside the built app, in the light and
the dark appearance. Each run also uploads them as the `screenshots-<head sha>` artifact.

These files match the screenshots artifact from CI run
[48926004256](https://github.com/shipyard-media/hashmark/actions/runs/48926004256) on
`c3d359e5a7922235b5b2c20a670bcca36b18f9a0` (macOS 27.0.1, Xcode 27.2), the latest green run on
`main` when this note was checked. The same bytes were recorded earlier from run
[48916434484](https://github.com/shipyard-media/hashmark/actions/runs/48916434484).

The band at the top of each window is where the toolbar sits. The window frame draws the toolbar,
and the views' snapshot can't include it. The menus and the Services menu are drawn by the system,
so they aren't captured; the tests check their items instead.
