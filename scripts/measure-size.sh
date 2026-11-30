#!/bin/bash
# Size of the Release app: total on disk, zipped (ditto, as for distribution), and its parts.
#   scripts/measure-size.sh            (builds Release first)
set -uo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project Hashmark.xcodeproj -scheme Hashmark -configuration Release -derivedDataPath build/DerivedData build -quiet >/dev/null 2>&1 || exit 1
A=build/DerivedData/Build/Products/Release/Hashmark.app
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
ditto -c -k --keepParent "$A" "$TMP/Hashmark.zip"
total=$(du -sk "$A" | awk '{print $1}')
printf "Hashmark.app: %.2f MiB on disk (%.2f MB), %.2f MB zipped\n" "$(echo "$total/1024" | bc -l)" "$(echo "$total*1024/1000000" | bc -l)" "$(echo "$(stat -f %z "$TMP/Hashmark.zip")/1000000" | bc -l)"
part() { [ -e "$A/$2" ] && printf "  %-34s %7.2f MB\n" "$1" "$(echo "$(du -sk "$A/$2" | awk '{print $1}')*1024/1000000" | bc -l)"; }
part "HashmarkCore binary" Contents/Frameworks/HashmarkCore.framework/Versions/A/HashmarkCore
part "HashmarkCore resources" Contents/Frameworks/HashmarkCore.framework/Versions/A/Resources
part "App binary" Contents/MacOS/Hashmark
part "App resources (Mermaid, icon)" Contents/Resources
part "Quick Look + thumbnail extensions" Contents/PlugIns
for f in "$A"/Contents/Resources/mermaid* "$A"/Contents/Frameworks/HashmarkCore.framework/Versions/A/Resources/{highlight,katex}*; do
  [ -f "$f" ] && printf "    %-32s %7.2f MB\n" "$(basename "$f")" "$(echo "$(stat -f %z "$f")/1000000" | bc -l)"
done
B=$A/Contents/Frameworks/HashmarkCore.framework/Versions/A/HashmarkCore
printf "  HashmarkCore exports: %d symbols (%d SwiftSoup)\n" "$(nm -gU -arch arm64 "$B" | wc -l)" "$(nm -gU -arch arm64 "$B" | grep -c '9SwiftSoup')"
