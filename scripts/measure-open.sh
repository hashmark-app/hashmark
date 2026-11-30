#!/bin/bash
# Release blocker: measures how fast Hashmark opens a realistic document.
#   scripts/measure-open.sh            builds Release, launches it 3 times, prints timings
# Fails (exit 1) if opening a document in the running app takes more than 200 ms
# to show the window or the rendered preview (averaged over the warm opens).
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build >/dev/null
APP="build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
python3 - "$WORK/sample.md" <<'PY'
import sys
parts = ["---\ntitle: Performance\n---\n# Big document\n"]
for i in range(1, 41):
    parts.append(f"## Section {i}\n\nSome **bold** text, a [link](https://example.com/{i}), `code`, math $x_{i}^2$ :rocket:.\n\n"
                 f"- [ ] task {i}\n- [x] done {i}\n\n```swift\nfunc s{i}(v: Int) -> Int {{\n    return v * 2 // comment\n}}\n```\n\n"
                 f"| Column | Value |\n| --- | --- |\n| a{i} | {i} |\n\n> [!NOTE]\n> Note {i}.\n")
open(sys.argv[1], "w").write("\n".join(parts))
PY
LOG="$WORK/trace.txt"
for run in 1 2 3; do
  HASHMARK_TRACE_OPEN=1 HASHMARK_TRACE_EXIT=1 HASHMARK_TRACE_SECOND="$WORK/sample.md" MDR_UI_TESTING=1 \
    MDR_OPEN_FILE="$WORK/sample.md" MDR_VIEW_MODE=1 "$APP" -ApplePersistenceIgnoreState YES 2>/dev/null >> "$LOG"
done
awk '
  /begin process start/ { phase = "cold" } /begin warm open/ { phase = "warm" }
  /window shown/ { v[phase "-window"] += $2; n[phase "-window"]++ }
  /preview content shown/ { v[phase "-preview"] += $2; n[phase "-preview"]++ }
  END {
    for (k in v) printf "%-14s %7.1f ms (avg of %d)\n", k, v[k] / n[k], n[k]
    fail = (v["warm-window"] / n["warm-window"] > 200) || (v["warm-preview"] / n["warm-preview"] > 200)
    if (fail) { print "FAIL: opening a document takes more than 200 ms"; exit 1 }
    print "OK: documents open in under 200 ms"
  }' "$LOG"
