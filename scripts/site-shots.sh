#!/bin/bash
# Website screenshots (docs/site-shots/): light and dark pairs of docs/site-shots/sample/README.md.
#   scripts/site-shots.sh
# 1. The main window in Split view: SiteShotsUITests against the Release app, with the sample
#    copied into a folder named Hashmark (only "README.md" shows in the window).
# 2. `hashmark cat` of the same file: the tool's real output, drawn by render-terminal.swift
#    with Terminal's Basic (light) and Pro (dark) colors.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/Hashmark"
cp docs/site-shots/sample/README.md "$WORK/Hashmark/README.md"
xcodegen generate -q
TEST_RUNNER_SITE_SHOTS_FILE="$WORK/Hashmark/README.md" xcodebuild test -project Hashmark.xcodeproj \
  -scheme HashmarkReleaseUITests -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData \
  -resultBundlePath "$WORK/shots.xcresult" -only-testing:HashmarkUITests/SiteShotsUITests/testHero -quiet
xcrun xcresulttool export attachments --path "$WORK/shots.xcresult" --output-path "$WORK/attachments" >/dev/null
python3 - "$WORK/attachments" <<'PY'
import json, os, shutil, sys
folder = sys.argv[1]
for test in json.load(open(os.path.join(folder, "manifest.json"))):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"].split("_0_")[0]
        if name.startswith("hero-"):
            shutil.copy(os.path.join(folder, a["exportedFileName"]), f"docs/site-shots/{name}.png")
PY
TOOL=build/DerivedData/Build/Products/Release/Hashmark.app/Contents/Helpers/hashmark
( printf '\033[1m$\033[0m hashmark cat README.md\n'; "$TOOL" cat --color --width 80 docs/site-shots/sample/README.md ) > "$WORK/cat.ansi"
swiftc -O -o "$WORK/render-terminal" scripts/render-terminal.swift
for theme in light dark; do "$WORK/render-terminal" "$WORK/cat.ansi" "docs/site-shots/cat-$theme.png" "$theme" 84; done
