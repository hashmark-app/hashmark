#!/bin/bash
# Open-to-preview time of the real Release app for documents of several sizes.
#   scripts/measure-open-sizes.sh <file.md>...   (e.g. the bench-*.md files HashmarkBench writes)
# For each file: 3 launches; each launch = 1 cold open (fresh process) + 3 warm opens
# of the same file in the running app. Every launch is killed after 60 s, so a hang
# shows up as "TIMEOUT" instead of stalling the run. Needs a Release build
# (xcodebuild -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build).
set -uo pipefail
cd "$(dirname "$0")/.."
APP="build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark"
CAP=${CAP:-60}
for file in "$@"; do
  LOG=$(mktemp)
  for run in 1 2 3; do
    HASHMARK_TRACE_OPEN=1 HASHMARK_TRACE_EXIT=1 HASHMARK_TRACE_SECOND="$file" MDR_UI_TESTING=1 \
      MDR_OPEN_FILE="$file" MDR_VIEW_MODE=1 "$APP" -ApplePersistenceIgnoreState YES 2>/dev/null >> "$LOG" &
    pid=$!
    ( sleep "$CAP"; kill -9 $pid 2>/dev/null && echo "TIMEOUT" >> "$LOG" ) &
    watchdog=$!
    wait $pid 2>/dev/null
    kill $watchdog 2>/dev/null; wait $watchdog 2>/dev/null
  done
  bytes=$(stat -f %z "$file")
  awk -v name="$(basename "$file")" -v bytes="$bytes" '
    /begin process start/ { phase = "cold" } /begin warm open/ { phase = "warm" }
    /window shown/ { v[phase "-window"] += $2; n[phase "-window"]++ }
    /preview content shown/ { v[phase "-preview"] += $2; n[phase "-preview"]++ }
    /TIMEOUT/ { timeouts++ }
    END {
      printf "%s (%d bytes):", name, bytes
      split("cold-window cold-preview warm-window warm-preview", keys, " ")
      for (i = 1; i <= 4; i++) { k = keys[i]; if (n[k]) printf "  %s %.1f ms (n=%d)", k, v[k] / n[k], n[k]; else printf "  %s -", k }
      if (timeouts) printf "  TIMEOUT x%d", timeouts
      printf "\n"
    }' "$LOG"
  rm -f "$LOG"
done
