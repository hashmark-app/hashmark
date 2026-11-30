#!/bin/bash
# Release check of Export as PDF and Print on a very large document (docs/perf-audit.md).
#   scripts/measure-export.sh [file.md]    (default: the 10 MB audit document, scripts/make-audit-doc.py)
# Builds the audit build (Release with the PerfAudit harness), opens the document, waits until it
# is fully loaded, then exports it to PDF as File ▸ Export as PDF does (minus the save panel), and
# prints it as File ▸ Print does (minus the print panel, to a PDF file). Fails (exit 1) unless:
#   1. the export finishes in under 30 s, with every page (first and last words in the PDF);
#   2. progress is shown in the window while it runs, moves, and is gone afterwards;
#   3. the main thread never stalls for more than 100 ms during the export;
#   4. Print produces the whole document too, in under 60 s.
# The file needs the words AUDITSTART and AUDITEND at its start and end.
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData-audit \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=HASHMARK_AUDIT HASHMARK_AUDIT_V2' build -quiet >/dev/null || exit 1
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
FILE=${1:-$WORK/audit-10mb.md}
[ $# -eq 0 ] && python3 scripts/make-audit-doc.py "$FILE"
fail=0
for mode in export-pdf print; do
  scripts/perf-audit.sh "$FILE" "$WORK/$mode" "" HASHMARK_AUDIT_MODE=$mode > /dev/null
  python3 - "$WORK/$mode" "$mode" <<'PY' || fail=1
import json, re, sys
out, mode = sys.argv[1], sys.argv[2]
r = json.load(open(f"{out}/results.json"))
log = open(f"{out}/log.txt").read().splitlines()
key = "exportPDF" if mode == "export-pdf" else "print"
e = r.get(key) or {}
ok = True
def check(cond, message):
    global ok
    if not cond:
        print("FAIL:", message); ok = False
secs = e.get("ms", 0) / 1000
print(f"{mode}: {'ok' if e.get('ok') else 'FAILED'}, {secs:.1f} s, {e.get('pages', 0)} pages, {e.get('bytes', 0) / 1e6:.0f} MB")
check(e.get("ok") and e.get("containsStart") and e.get("containsEnd"), f"{mode}: the PDF is missing the start or end of the document")
if mode == "export-pdf":
    check(secs < 30, "export took 30 s or more")
    samples = e.get("progressSamples", [])
    shown = [s for s in samples if s["shown"]]
    print(f"progress shown in {len(shown)} of {len(samples)} samples, " +
          ", ".join(f"{s['fraction']:.0%} at {s['s']:.1f} s" for s in shown[::max(1, len(shown) // 6)]))
    check(len(shown) >= max(1, len(samples) - 2), "progress not shown while exporting")
    check(len({s["fraction"] for s in shown}) > 2, "progress never moved")
    check(not e.get("progressStillShownAfter"), "progress still shown after the export")
    # Stalls during the export: the trace marks bound it ("STALL <ms> ms at <end> ms").
    times = [float(l.split()[1]) for l in log if l.startswith("OPEN-TRACE") and "export PDF:" in l]
    start, end = (min(times), max(times)) if times else (0, 0)
    stalls = [l for l in log if l.startswith("STALL") and start <= float(l.split()[4]) - float(l.split()[1]) <= end]
    for s in stalls: print(" ", s)
    check(not stalls, "the main thread stalled for more than 100 ms during the export")
else:
    check(secs < 60, "print took 60 s or more")
sys.exit(0 if ok else 1)
PY
done
[ $fail -eq 0 ] && echo OK
exit $fail
