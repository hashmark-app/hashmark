# Markdown Reference

Welcome to **Hashmark**. Switch views with **⌘1** (Editor), **⌘2** (Split), **⌘3** (Preview) and **⌘4** (Live: formatting as you type).
This document is untitled — edit it freely, it's yours.

> [!TIP]
> **⇧⌘P** opens the command palette, **⇧⌘O** finds any file (and text inside files), and **⌃⌘S** shows the outline and folder sidebar.
> Files changed by other apps reload automatically — the changed parts glow for a moment.

## Markdown in, Markdown out

- **Paste from AI.** Copy an answer and press **⌘V** in the editor. Hashmark keeps Markdown source and converts formatted answers into Markdown. **File ▸ New from Clipboard** starts a separate note.
- **Import.** Choose **File ▸ Import…** and select a file, such as a PDF or a Word (.docx) document. Each file opens in its own unsaved Markdown tab. Save it wherever you like.
- **Copy for AI.** Select a passage, or leave the selection empty to copy the whole document. Choose **Edit ▸ Copy for AI** (**⇧⌘A**) to copy the Markdown for your prompt. The status bar shows the character count and an estimated token count.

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

## Math, diagrams and emoji

Inline math $E = mc^2$, and display math:

$$
\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}
$$

```mermaid
graph LR
  Write --> Preview --> Share
```

Emoji shortcodes work too :sparkles: :rocket:

## Alerts

> [!NOTE]
> Useful information.

> [!WARNING]
> Something to be careful about.

## Pasting and dropping

Paste a screenshot and it's saved next to your document in `images/`. Paste a link onto selected text to make it a link. Paste a spreadsheet range or drop a CSV file to get a table, and paste from a web page to get clean Markdown (⌥⇧⌘V pastes plain text). In the preview, click a table cell to edit it; Tab moves to the next cell.

[^1]: Footnotes are rendered at the bottom of the document.
