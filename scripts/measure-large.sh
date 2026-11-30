#!/bin/bash
# Release check for opening documents of any size (docs/benchmarks.md).
#   scripts/measure-large.sh [file.md ...]   (default: generated 10 KB, 1 MB and 10 MB documents)
#   RUNS=3 (default) launches per file; each cell is the median of the runs.
#   SPARE_WINDOW=0 turns off the spare window built while idle (WindowPool), so warm opens pay
#   the whole cost of building a window (it masks that cost; see docs/perf-deep-dive.md).
# Each run launches the Release app on the document (cold), then opens it twice more in the
# running app (warm; the run's warm value is the slower of the two). Fails (exit 1) unless, for
# every file, the medians meet:
#   1. warm: the window with its first screen of editor text appears in under 200 ms;
#   2. warm: the preview's first screen appears in under 200 ms (under 500 ms for files of 5 MB or more);
#   3. cold: launching the app to a visible document takes under 500 ms;
#   4. once a window is on screen, the main thread never stalls for more than 100 ms (until 5 s
#      after the last whole document is in the preview). Opening a window is main-thread work
#      that ends with the window appearing; bars 1 and 3 cover it.
# and in every run the whole document reaches the preview within 60 s.
# Stalls are logged by a 10 ms timer on the main thread (OpenTrace) when it fires over 100 ms late.
# "Window" is when its first frame has been sent to the screen. "Preview" is when WebKit reports
# the first content inserted and the window is on screen (it paints within a frame or two).
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build -quiet >/dev/null 2>&1 || exit 1
APP="build/DerivedData/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark"
RUNS=${RUNS:-3}
WORK=$(mktemp -d)
trap '[ -n "${KEEP_LOG:-}" ] && mkdir -p "$KEEP_LOG" && cp "$WORK"/trace-* "$KEEP_LOG"/ 2>/dev/null; rm -rf "$WORK"' EXIT
FILES=("$@")
if [ ${#FILES[@]} -eq 0 ]; then
  for size in 10000 1000000 10000000; do
    python3 scripts/make-audit-doc.py "$WORK/doc-$size.md" $size
    FILES+=("$WORK/doc-$size.md")
  done
fi
n=0
for FILE in "${FILES[@]}"; do
  for run in $(seq 1 "$RUNS"); do
    n=$((n + 1))
    LOG="$WORK/trace-$n.txt"
    echo "$FILE" > "$WORK/trace-$n.file"
    sysctl -n vm.loadavg | awk '{print $2}' > "$WORK/trace-$n.load"  # 1-minute load average at launch
    HASHMARK_NO_SPARE_WINDOW=$([ "${SPARE_WINDOW:-1}" = 0 ] && echo 1 || echo 0) HASHMARK_TRACE_OPEN=1 HASHMARK_TRACE_SECOND="$FILE" HASHMARK_TRACE_SECOND_COUNT=2 HASHMARK_TRACE_SECOND_AFTER_FULL=1 MDR_UI_TESTING=1 MDR_OPEN_FILE="$FILE" MDR_VIEW_MODE=1 \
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
  done
done
python3 - "$WORK" "$RUNS" <<'PY'
import glob, os, re, statistics, sys
work, runs = sys.argv[1], int(sys.argv[2])

def parse(path):
    cold, warm, phase, shown = {}, {"window": 0.0, "preview": 0.0}, None, 1e12
    longest, stalls, fulls, warms = 0.0, [], 0, 0
    for line in open(path):
        if "begin process start" in line:
            phase, shown = "cold", 1e12
        elif "begin warm open" in line:
            phase, shown = "warm", 1e12
            warms += 1
        m = re.match(r"OPEN-TRACE\s+([\d.]+) ms\s+(.*)", line)
        if m:
            t, label = float(m.group(1)), m.group(2).strip()
            key = {"window shown": "window", "preview content shown": "preview", "full preview shown": "full"}.get(label)
            if key == "window": shown = t
            if key == "full": fulls += 1
            if key and phase == "cold": cold.setdefault(key, t)
            elif key in ("window", "preview") and phase == "warm": warm[key] = max(warm[key], t)
        m = re.match(r"STALL ([\d.]+) ms at ([\d.]+) ms", line)
        if m:
            ms, end = float(m.group(1)), float(m.group(2))
            if end - ms >= shown:  # started after this open's window appeared
                stalls.append(line.strip())
                longest = max(longest, ms)
    return dict(coldWindow=cold.get("window"), coldFull=cold.get("full"),
                warmWindow=warm["window"] if warms == 2 and warm["window"] else None,
                warmPreview=warm["preview"] if warms == 2 and warm["preview"] else None,
                longest=longest, stalls=stalls, fulls=fulls)

results = {}
traces = sorted(glob.glob(os.path.join(work, "trace-*.txt")), key=lambda p: int(re.findall(r"\d+", os.path.basename(p))[0]))
for path in traces:
    f = open(path[:-4] + ".file").read().strip()
    results.setdefault(f, []).append(parse(path))

def label(f):
    b = os.path.getsize(f)
    return f"{b / 1e6:.0f} MB" if b >= 1e6 else f"{b / 1e3:.0f} KB"

rows = [("Warm: window + first editor screen", "warmWindow", "< 200 ms", lambda b: 200),
        ("Warm: preview first screen", "warmPreview", "< 200 ms (< 500 ms from 5 MB)", lambda b: 500 if b >= 5_000_000 else 200),
        ("Cold: launch to a visible document", "coldWindow", "< 500 ms", lambda b: 500),
        ("Longest freeze once a window is up", "longest", "≤ 100 ms", lambda b: 100.0001)]
fail = False
files = list(results)
print(("Spare window OFF. " if os.environ.get("SPARE_WINDOW") == "0" else "") + f"Release, median of {runs} runs (each run's warm value is the slower of its 2 warm opens); runs in brackets")
print("| | " + " | ".join(label(f) for f in files) + " | Bar |")
print("| --- | " + " | ".join("---:" for _ in files) + " | --- |")
for title, key, bar, limit in rows:
    cells = []
    for f in files:
        values = [r[key] for r in results[f]]
        v = None if any(x is None for x in values) else statistics.median(values)
        ok = v is not None and v < limit(os.path.getsize(f))
        fail |= not ok
        each = "/".join("—" if x is None else f"{x:.0f}" for x in values)
        shown = "—" if v is None else ("none over 100 ms" if key == "longest" and v == 0 else f"{v:.0f} ms")
        cells.append(shown + (" ✅" if ok else " ❌") + ("" if key == "longest" and v == 0 else f" ({each})"))
    print(f"| {title} | " + " | ".join(cells) + f" | {bar} |")
loads = {}
for path in traces:
    f = open(path[:-4] + ".file").read().strip()
    lp = path[:-4] + ".load"
    loads.setdefault(f, []).append(open(lp).read().strip() if os.path.exists(lp) else "?")
print("Load average (1 min) at each launch: " + "; ".join(f"{label(f)} " + "/".join(loads[f]) for f in files))
for f in files:
    for i, r in enumerate(results[f], 1):
        if r["coldFull"] is None or r["coldFull"] >= 60000 or r["fulls"] < 3:
            print(f"FAIL: {label(f)} run {i}: a whole document did not reach the preview within 60 s")
            fail = True
        for s in r["stalls"]:
            print(f"  {label(f)} run {i}: {s}")
print("FAIL" if fail else "OK")
sys.exit(1 if fail else 0)
PY
