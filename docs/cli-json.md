# `hashmark --json` and `hashmark mcp`

`--json` goes before the subcommand. Success is one JSON object on standard output. Failure is
one JSON object on standard error. The exit code is the same with or without `--json`.

Objects are pretty-printed, with keys sorted, and end with a newline. Field names are the
contract. `null` is JSON null.

```sh
hashmark --json stats README.md
hashmark --json headings README.md
hashmark --json html --page README.md
hashmark --json cat --width 80 README.md
```

## Success objects

Every success object has `"ok": true` and a `"command"` string.

### open

`hashmark [--json] [--wait] [<file|folder> …]` and piped input.

```json
{
  "command": "open",
  "ok": true,
  "paths": ["README.md"],
  "stdin": false,
  "wait": false
}
```

`paths` is the files or folders that were opened (absolute paths). `stdin` is true when the
document came from a pipe or `-`. `wait` is true when `--wait` was set. Without `--json`, a
successful open prints nothing.

### cat

`hashmark [--json] cat [--color=auto|always|never] [--no-color] [--width N] [--front-matter] [<file>]`

```json
{
  "command": "cat",
  "ok": true,
  "styled": false,
  "text": "One\n",
  "width": 80
}
```

`text` is the terminal rendering (the same bytes the command prints without `--json`). `styled`
is whether that text contains ANSI styling. `width` is the wrap width, or `null` when the output
is not wrapped (a pipe, unless `--width` is set).

### headings

`hashmark [--json] headings [<file>]`

```json
{
  "command": "headings",
  "headings": [
    {"anchor": "one", "level": 1, "line": 1, "title": "One"}
  ],
  "ok": true
}
```

`level` is 1–6. `line` is the 1-based source line. `anchor` is the heading's HTML id. Without
`--json`, each heading is one line: `<line><tab><indent><marks> <title>`.

### stats

`hashmark [--json] stats [<file>]`

```json
{
  "characters": 11,
  "command": "stats",
  "ok": true,
  "reading_minutes": 1,
  "words": 2,
  "words_per_minute": 230
}
```

`words` uses the status-bar rule: markdown marks are not words, and neither are link or image
targets. `characters` is the Swift character count of the decoded text. `reading_minutes` is
`words / 230`, rounded up, and `0` for an empty document. `words_per_minute` is always `230`.

### html

`hashmark [--json] html [--front-matter] [--page] [<file>]`

```json
{
  "command": "html",
  "html": "<h1 data-line=\"1\" id=\"one\">One</h1>\n",
  "ok": true,
  "page": false
}
```

`html` is a sanitized fragment. With `--page` it is a standalone page (`page` is then `true`):
scripts forbidden, no network. `--front-matter` includes YAML front matter; it is hidden by
default.

### version

`hashmark [--json] --version`

```json
{"command": "version", "ok": true, "version": "1.0"}
```

`version` is the app's short version, or `"unknown"` when the app cannot be found.

### help

`hashmark [--json] --help`

```json
{"command": "help", "ok": true, "text": "Usage:\n  hashmark …"}
```

`text` is the full help text.

### mcp

`hashmark mcp` does not print a `--json` success object. It speaks JSON-RPC on standard input
and output. See [MCP](#mcp).

## Errors

```json
{
  "error": {"code": "needs_input", "message": "cat needs a file (or piped input)"},
  "ok": false
}
```

`code` is stable. `message` is the same sentence the command prints without `--json` (without
the `hashmark: ` prefix).

| `code` | Exit | When |
| --- | --- | --- |
| `unknown_option` | 64 | An option the command does not have (`--json` after the subcommand counts). |
| `missing_value` | 64 | `--width` with no number. |
| `invalid_value` | 64 | `--color=sometimes`, or `--width` below 20 or not an integer. |
| `too_many_files` | 64 | `cat`, `headings`, `stats`, or `html` given more than one file. |
| `stdin_with_files` | 64 | `-` together with file paths. |
| `needs_input` | 64 | `cat`, `headings`, `stats`, or `html` with no file and no pipe. |
| `usage` | 64 | A usage failure that is not one of the codes above. |
| `no_input` | 66 | The file or folder does not exist, or cannot be read. |
| `unavailable` | 69 | Hashmark.app cannot be found, or the running app did not answer an open. |
| `spool_failed` | 1 | Piped input for an open could not be stored for the app. |
| `open_failed` | 1 | The app acknowledged an open and reported an error. |
| `error` | 1 | Any other failure. |

Exit codes: 0 success, 64 usage (`EX_USAGE`), 66 no input (`EX_NOINPUT`), 69 unavailable
(`EX_UNAVAILABLE`), 1 any other failure.

## MCP

`hashmark mcp` is a Model Context Protocol server on standard input and output (JSON-RPC 2.0,
newline delimited, protocol `2024-11-05`). It handles `initialize`, `notifications/initialized`,
`ping`, `tools/list`, and `tools/call`.

The server is read-only. The tools render, list headings, count, and check a document. They do
not write files, open windows, or use the network. A tool takes `markdown` or `path`, never both.
A missing file is a tool error (`isError: true`). The tool text is the same JSON as `--json`.

Point the client at the `hashmark` binary inside the app.

### Claude Desktop

`~/Library/Application Support/Claude/claude_desktop_config.json`:

```json
{
  "mcpServers": {
    "hashmark": {
      "command": "/Applications/Hashmark.app/Contents/Helpers/hashmark",
      "args": ["mcp"]
    }
  }
}
```

### Codex

`~/.codex/config.toml`:

```toml
[mcp_servers.hashmark]
command = "/Applications/Hashmark.app/Contents/Helpers/hashmark"
args = ["mcp"]
```

### Tools

No property is required. `additionalProperties` is false on every schema.

**render_markdown** — terminal rendering, the same as `hashmark cat`.

| Property | Type | Meaning |
| --- | --- | --- |
| `markdown` | string | Markdown source. Use this or `path`, not both. |
| `path` | string | Path of a Markdown file to read. Use this or `markdown`, not both. |
| `styled` | boolean | ANSI styling. Default false. |
| `width` | integer | Wrap at this many columns (at least 20). Omit for no wrapping. |
| `front_matter` | boolean | Include YAML front matter. Default false. |

**render_html** — sanitized HTML. A fragment, or a page with `page: true` (no scripts, no network).

| Property | Type | Meaning |
| --- | --- | --- |
| `markdown` | string | Markdown source. Use this or `path`, not both. |
| `path` | string | Path of a Markdown file to read. Use this or `markdown`, not both. |
| `front_matter` | boolean | Include YAML front matter. Default false. |
| `page` | boolean | Wrap the fragment in a standalone HTML page. Default false. |
| `title` | string | Page title, used only with `page: true`. |

**outline** — headings: `level`, `title`, 1-based `line`, `anchor`.

| Property | Type | Meaning |
| --- | --- | --- |
| `markdown` | string | Markdown source. Use this or `path`, not both. |
| `path` | string | Path of a Markdown file to read. Use this or `markdown`, not both. |
| `front_matter` | boolean | Ignored. Headings come from the body. |

**stats** — `words`, `characters`, `reading_minutes`, `words_per_minute` (230).

| Property | Type | Meaning |
| --- | --- | --- |
| `markdown` | string | Markdown source. Use this or `path`, not both. |
| `path` | string | Path of a Markdown file to read. Use this or `markdown`, not both. |

**validate** — the file can be read and rendered. Reports `valid`, `headings` (a count),
`words`, and `characters`. Does not modify the file.

| Property | Type | Meaning |
| --- | --- | --- |
| `markdown` | string | Markdown source. Use this or `path`, not both. |
| `path` | string | Path of a Markdown file to read. Use this or `markdown`, not both. |
