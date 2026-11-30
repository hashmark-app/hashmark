#!/bin/bash
# Launch time and memory with highlight.js + KaTeX loaded on demand (as a document that needs
# them opens). The eager-vs-on-demand comparison in docs/benchmarks.md was made with a flag that
# was removed when on-demand loading shipped.
#   scripts/measure-lazy.sh <prose.md> <code.md>     (needs a Release build)
# For each case, 3 cold launches: window and preview times, and the app's own memory
# (phys_footprint) one second after the preview shows. Mermaid is always loaded on first
# use (only when a document has a diagram), in its own web content process.
set -uo pipefail
cd "$(dirname "$0")/.."
APP="build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark"
for prewarm in on-demand; do
  for file in "$@"; do
    LOG=$(mktemp)
    for run in 1 2 3; do
      HASHMARK_TRACE_OPEN=1 MDR_UI_TESTING=1 MDR_OPEN_FILE="$file" MDR_VIEW_MODE=1 "$APP" -ApplePersistenceIgnoreState YES 2>/dev/null > "$LOG.run" &
      pid=$!
      for _ in $(seq 1 300); do grep -q "MEMORY .* 1s-after-first-preview" "$LOG.run" 2>/dev/null && break; perl -e 'select(undef,undef,undef,0.1)'; done
      kill $pid 2>/dev/null; wait $pid 2>/dev/null
      cat "$LOG.run" >> "$LOG"
    done
    awk -v name="$(basename "$file")" -v prewarm=$prewarm '
      /window shown/ { w += $2; nw++ } /preview content shown/ { p += $2; np++ }
      /^MEMORY .* 1s-after-first-preview/ { m += $2; nm++ }
      END { printf "%-9s %-22s window %6.1f ms  preview %6.1f ms  memory %5.1f MB  (n=%d)\n", prewarm, name, w/nw, p/np, m/nm, nm }' "$LOG"
    rm -f "$LOG" "$LOG.run"
  done
done
