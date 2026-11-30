# Markdown Reference

Welcome to **Hashmark**. Switch views with **⌘1** (Editor), **⌘2** (Split) and **⌘3** (Preview).
This document is untitled — edit it freely, it's yours.

## Text

*Italic* or _italic_, **bold**, ***both***, ~~strikethrough~~, `inline code`, and <kbd>⌘</kbd><kbd>P</kbd> keys.

## Task lists

Click the checkboxes in the preview — the source updates instantly (and ⌘Z undoes it).

- [x] Write some markdown
- [ ] Check this item in the preview
- [ ] Nested tasks work too
  - [ ] Like this one

## Lists

1. First
2. Second
   - Nested bullet
   - Another

## Links & images

Visit <https://commonmark.org> or [GitHub Flavored Markdown](https://github.github.com/gfm/).
Relative images such as `![logo](images/logo.png)` load from next to the saved file.
Remote images are blocked unless you enable **View ▸ Load Remote Images**.

## Code

```swift
func greet(_ name: String) -> String {
    "Hello, \(name)!"
}
```

## Tables

| Feature        | Supported | Notes                    |
| :------------- | :-------: | -----------------------: |
| Tables         |    ✅     |          Alignment works |
| Task lists     |    ✅     |            Click to toggle |
| Footnotes      |    ✅     | Like this one[^1]        |

## Quotes

> Markdown is intended to be as easy-to-read and easy-to-write as is feasible.

## Safe HTML

<details>
<summary>Click to expand</summary>

Simple HTML such as `<details>`, `<kbd>`, `<sup>` and `<sub>` is allowed.
Scripts, styles, forms, frames and event handlers are always removed.

</details>

<script>alert("this never runs")</script>

---

[^1]: Footnotes are rendered at the bottom of the document.
