#!/bin/bash
# Release regression test for very large documents.
#   scripts/measure-large.sh [file.md]    (default: a generated 10 MB document)
# Builds Release, opens the document in a fresh process and fails (exit 1) unless:
#   - the window is shown in under 2 s,
#   - the preview shows the document (its opening) in under 2 s,
#   - the main thread never stalls for more than 250 ms, from the window appearing
#     until 5 s after the whole document is in the preview (the editor stays responsive),
#   - the whole document reaches the preview within 60 s.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build -quiet >/dev/null || exit 1
APP="build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FILE=${1:-$WORK/large.md}
if [ $# -eq 0 ]; then
  python3 - "$FILE" <<'PY'
import sys
langs = ["swift", "javascript", "python", "rust", "json"]
parts, size, i = ["---\ntitle: Large\n---\n# A very large document\n"], 0, 0
while size < 10_000_000:
    i += 1
    lang = langs[i % len(langs)]
    block = (f"## Section {i}\n\nParagraph {i} with **bold**, *italic*, `code`, a [link](https://example.com/{i}) "
             f"and math $a_{{{i}}}^2 + b^2$. " * 3 + "\n\n"
             f"- [ ] task {i}\n- [x] done {i}\n- item with ~~strike~~\n\n"
             f"```{lang}\nfunction f{i}(x) {{\n  return x * {i}; // comment\n}}\n```\n\n"
             f"| Column | Value | Note |\n| --- | ---: | --- |\n| a{i} | {i} | text |\n| b{i} | {i * 2} | more |\n\n"
             f"> Quote {i}: something worth saying.\n\n")
    parts.append(block)
    size += len(block)
open(sys.argv[1], "w").write("".join(parts))
PY
fi
LOG="$WORK/trace.txt"
HASHMARK_TRACE_OPEN=1 MDR_UI_TESTING=1 MDR_OPEN_FILE="$FILE" MDR_VIEW_MODE=1 "$APP" -ApplePersistenceIgnoreState YES 2>/dev/null > "$LOG" &
pid=$!
for _ in $(seq 1 600); do
  grep -q "1s-after-full-preview" "$LOG" 2>/dev/null && break
  kill -0 $pid 2>/dev/null || break
  perl -e 'select(undef, undef, undef, 0.1)'
done
# Keep watching after the page has the whole document (WebKit paints it after that).
perl -e 'select(undef, undef, undef, 4)'
kill $pid 2>/dev/null; wait $pid 2>/dev/null
echo "$(basename "$FILE"): $(stat -f %z "$FILE") bytes"
awk '
  /window shown/ { window = $2 } /preview content shown/ { preview = $2 }
  /editor fully highlighted/ { highlighted = $2 } /full preview shown/ { full = $2 }
  /^STALL/ { stalls = stalls "  " $0 "\n"; if ($2 > longest) longest = $2 }
  /LONGEST-STALL/ { if ($2 > longest) longest = $2 }
  /^MEMORY .* 1s-after-full-preview/ { memory = $2 }
  END {
    printf "window shown              %8.1f ms\n", window
    printf "preview shows document    %8.1f ms\n", preview
    printf "editor fully highlighted  %8.1f ms\n", highlighted
    printf "whole document in preview %8.1f ms\n", full
    printf "longest main-thread stall %8.0f ms\n", longest
    if (memory != "") printf "app memory, full preview  %8.1f MB\n", memory
    if (stalls != "") printf "stalls over 100 ms:\n%s", stalls
    fail = 0
    if (window == "" || window >= 2000) { print "FAIL: window took 2 s or more"; fail = 1 }
    if (preview == "" || preview >= 2000) { print "FAIL: preview took 2 s or more"; fail = 1 }
    if (full == "" || full >= 60000) { print "FAIL: the whole document did not reach the preview within 60 s"; fail = 1 }
    if (longest == "" || longest > 250) { print "FAIL: the main thread stalled for more than 250 ms"; fail = 1 }
    if (!fail) print "OK: large documents open in under 2 s and the editor stays responsive"
    exit fail
  }' "$LOG"
