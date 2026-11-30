#!/bin/bash
# Experience audit of a very large document (docs/perf-audit.md).
#   scripts/perf-audit.sh <file.md> <out dir> [app binary] [extra env, e.g. HASHMARK_AUDIT_NO_CV=1]
# The file needs the words AUDITSTART, AUDITMIDDLE and AUDITEND at its start, middle and end.
# Needs an audit build (the harness is compiled out of normal builds):
#   xcodebuild -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData-audit \
#     'SWIFT_ACTIVE_COMPILATION_CONDITIONS=HASHMARK_AUDIT HASHMARK_AUDIT_V2' build
set -uo pipefail
cd "$(dirname "$0")/.."
FILE=$1; OUT=$2
APP=${3:-build/DerivedData-audit/Build/Products/Release/Hashmark.app/Contents/MacOS/Hashmark}
shift 3 2>/dev/null || shift $#
rm -rf "$OUT"; mkdir -p "$OUT"
env "$@" HASHMARK_AUDIT="$OUT" HASHMARK_AUDIT_STAY=1 HASHMARK_TRACE_OPEN=1 MDR_UI_TESTING=1 MDR_OPEN_FILE="$FILE" MDR_VIEW_MODE="${VIEW_MODE:-1}" \
  "$APP" -ApplePersistenceIgnoreState YES > "$OUT/log.txt" 2>&1 &
pid=$!
for _ in $(seq 1 7200); do
  grep -q "AUDIT done" "$OUT/log.txt" 2>/dev/null && break
  kill -0 $pid 2>/dev/null || break
  perl -e 'select(undef, undef, undef, 0.5)'
done
if grep -q "AUDIT done" "$OUT/log.txt"; then
  swift scripts/audit-ax.swift $pid > "$OUT/accessibility.json" 2>&1
else
  echo '{"error": "audit did not finish within 60 minutes"}' > "$OUT/accessibility.json"
fi
kill $pid 2>/dev/null; wait $pid 2>/dev/null
grep -E "^AUDIT|^STALL|LONGEST" "$OUT/log.txt"
