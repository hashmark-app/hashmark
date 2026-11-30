#!/bin/bash
# Release check for opening documents of any size, including very large ones.
#   scripts/measure-large.sh [file.md]    (default: a generated 10 MB document)
# Builds Release, opens the document in a fresh process (cold), then opens it again twice in
# the running app (warm). Fails (exit 1) unless:
#   1. warm: the window with its first screen of editor text appears in under 200 ms;
#   2. warm: the preview's first screen appears in under 200 ms (under 500 ms for files of 5 MB or more);
#   3. cold: launching the app to a visible document takes under 500 ms;
#   4. once a window is on screen, the main thread never stalls for more than 100 ms, until 5 s
#      after the last whole document is in the preview (opening a window is main-thread work
#      that ends with the window appearing; bars 1 and 3 cover it);
#   5. the whole document reaches the preview within 60 s.
# "Window" is measured when its first frame has been sent to the screen; "preview" when WebKit
# reports the content inserted (it paints within a frame or two after).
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
BYTES=$(stat -f %z "$FILE")
LOG="$WORK/trace.txt"
HASHMARK_TRACE_OPEN=1 HASHMARK_TRACE_SECOND="$FILE" HASHMARK_TRACE_SECOND_COUNT=2 HASHMARK_TRACE_SECOND_AFTER_FULL=1 MDR_UI_TESTING=1 MDR_OPEN_FILE="$FILE" MDR_VIEW_MODE=1 \
  "$APP" -ApplePersistenceIgnoreState YES 2>/dev/null > "$LOG" &
pid=$!
# Wait for the third whole-document render (cold + 2 warm), then keep watching for 5 s.
for _ in $(seq 1 1800); do
  [ "$(grep -c '1s-after-full-preview' "$LOG" 2>/dev/null)" -ge 3 ] && break
  kill -0 $pid 2>/dev/null || break
  perl -e 'select(undef, undef, undef, 0.1)'
done
perl -e 'select(undef, undef, undef, 4)'
kill $pid 2>/dev/null; wait $pid 2>/dev/null
echo "$(basename "$FILE"): $BYTES bytes"
awk -v bytes="$BYTES" '
  /begin process start/ { phase = "cold"; shown = 1e12 } /begin warm open/ { phase = "warm"; warm++; shown = 1e12 }
  /window shown/ { shown = $2; if (phase == "cold") coldWindow = $2; else { if ($2 > warmWindow) warmWindow = $2 } }
  /preview content shown/ { if (phase == "cold") coldPreview = $2; else { if ($2 > warmPreview) warmPreview = $2 } }
  /full preview shown/ { if (phase == "cold") coldFull = $2; else if ($2 > warmFull) warmFull = $2; fulls++ }
  # "STALL <ms> ms at <end> ms": counted if it started after the window of this open appeared.
  /^STALL/ { if ($5 - $2 >= shown) { stalls = stalls "  " $0 "\n"; if ($2 > longest) longest = $2 } else opens++ }
  END {
    previewLimit = bytes >= 5000000 ? 500 : 200
    printf "cold: window %.0f ms, preview %.0f ms, whole document %.1f s\n", coldWindow, coldPreview, coldFull / 1000
    printf "warm (worst of %d): window %.0f ms, preview %.0f ms, whole document %.1f s\n", warm, warmWindow, warmPreview, warmFull / 1000
    printf "longest main-thread stall: %.0f ms\n", longest
    if (stalls != "") printf "stalls over 100 ms:\n%s", stalls
    fail = 0
    if (warm < 1 || warmWindow == "" || warmWindow >= 200) { print "FAIL: warm window took 200 ms or more"; fail = 1 }
    if (warm < 1 || warmPreview == "" || warmPreview >= previewLimit) { printf "FAIL: warm preview took %d ms or more\n", previewLimit; fail = 1 }
    if (coldWindow == "" || coldWindow >= 500) { print "FAIL: cold launch to a visible document took 500 ms or more"; fail = 1 }
    if (longest > 100) { print "FAIL: the main thread stalled for more than 100 ms"; fail = 1 }
    if (coldFull == "" || coldFull >= 60000 || fulls < 3) { print "FAIL: a whole document did not reach the preview within 60 s"; fail = 1 }
    if (!fail) print "OK"
    exit fail
  }' "$LOG"
