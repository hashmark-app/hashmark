#!/bin/bash
# The direct download: Hashmark.dmg, signed with Developer ID, notarized and stapled.
#
# Archives the Direct configuration (Release plus the embedded `hashmark` command and its MCP
# server, the app unsandboxed; see project.yml), exports it with method developer-id, makes
# Hashmark.dmg (the app and a link to /Applications), signs the dmg, notarizes it, staples the
# ticket, checks it with Gatekeeper and prints its SHA-256. The App Store build (Release) is not
# touched.
#
#   scripts/release-direct.sh [--no-notarize] [--output DIR]
#
#   --no-notarize   stop after the signed dmg (no notary credentials needed). Gatekeeper's
#                   check of the app is skipped too: it rejects an app that isn't notarized yet.
#   --output DIR    where everything goes (default: build/direct-release)
#
# Environment:
#   DEVELOPMENT_TEAM       the team id (required; never committed)
#   DEVELOPER_ID_IDENTITY  the identity that signs the dmg, and with SIGNING_STYLE=manual the
#                          app (default: "Developer ID Application")
#   SIGNING_STYLE          automatic (default): archive with Apple Development and let Xcode sign
#                          the export with Developer ID (it can do that in the cloud, with
#                          -allowProvisioningUpdates). manual: sign the archive and the export with
#                          DEVELOPER_ID_IDENTITY from the keychain (CI).
#   SIGNING_KEYCHAIN       a keychain to find the identity in (CI's temporary keychain); optional
#   ASC_KEY_PATH, ASC_KEY_ID, ASC_ISSUER_ID
#                          the App Store Connect API key for notarytool (and, if set, for Xcode's
#                          cloud signing in the export)
#
# Nothing here prints a key or a certificate: only paths and names are passed along.
set -euo pipefail

notarize=1
out=build/direct-release
while [ $# -gt 0 ]; do
  case "$1" in
    --no-notarize) notarize=0 ;;
    --output) shift; out="${1:?--output needs a folder}" ;;
    -h|--help) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "release-direct: unknown option $1 (see --help)" >&2; exit 64 ;;
  esac
  shift
done

cd "$(dirname "$0")/.."
fail() { echo "release-direct: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

: "${DEVELOPMENT_TEAM:?set DEVELOPMENT_TEAM to the team id}"
identity="${DEVELOPER_ID_IDENTITY:-Developer ID Application}"
style="${SIGNING_STYLE:-automatic}"
case "$style" in automatic|manual) ;; *) fail "SIGNING_STYLE must be automatic or manual" ;; esac
keychain_args=()
[ -n "${SIGNING_KEYCHAIN:-}" ] && keychain_args=(--keychain "$SIGNING_KEYCHAIN")
if [ "$notarize" = 1 ]; then
  : "${ASC_KEY_PATH:?set ASC_KEY_PATH (or pass --no-notarize)}"
  : "${ASC_KEY_ID:?set ASC_KEY_ID (or pass --no-notarize)}"
  : "${ASC_ISSUER_ID:?set ASC_ISSUER_ID (or pass --no-notarize)}"
  [ -r "$ASC_KEY_PATH" ] || fail "can't read ASC_KEY_PATH"
fi

# Whether the Developer ID identity is in the keychain (names only; nothing is printed).
has_identity() {
  security find-identity -v -p codesigning ${SIGNING_KEYCHAIN:+"$SIGNING_KEYCHAIN"} 2>/dev/null | grep -qF "\"$identity"
}
if [ "$style" = manual ] && ! has_identity; then
  fail "no \"$identity\" signing identity in the keychain (SIGNING_STYLE=manual signs the app with it)"
fi

archive="$out/Hashmark.xcarchive"
export_dir="$out/export"
app="$export_dir/Hashmark.app"
dmg="$out/Hashmark.dmg"
rm -rf "$out"
mkdir -p "$out"

step "Archiving the Direct configuration ($style signing)"
if [ "$style" = manual ]; then
  signing=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity" PROVISIONING_PROFILE_SPECIFIER=)
  [ -n "${SIGNING_KEYCHAIN:-}" ] && signing+=("OTHER_CODE_SIGN_FLAGS=--keychain $SIGNING_KEYCHAIN")
else
  signing=(CODE_SIGN_STYLE=Automatic "CODE_SIGN_IDENTITY=Apple Development")
fi
xcodebuild archive -project Hashmark.xcodeproj -scheme Hashmark -configuration Direct \
  -destination 'generic/platform=macOS' -archivePath "$archive" \
  "DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" ENABLE_HARDENED_RUNTIME=YES "${signing[@]}" \
  > "$out/archive.log" 2>&1 || { tail -30 "$out/archive.log"; fail "archive failed (log: $out/archive.log)"; }

step "Exporting with method developer-id"
options="$out/ExportOptions.plist"
cp packaging/ExportOptions-DeveloperID.plist "$options"
/usr/libexec/PlistBuddy -c "Add :teamID string $DEVELOPMENT_TEAM" "$options"
/usr/libexec/PlistBuddy -c "Set :signingStyle $style" "$options"
export_args=()
if [ "$style" = manual ]; then
  /usr/libexec/PlistBuddy -c "Add :signingCertificate string $identity" "$options"
else
  # Xcode may sign with a cloud-managed Developer ID certificate; with an API key it needs no
  # signed-in Xcode account.
  export_args=(-allowProvisioningUpdates)
  if [ -n "${ASC_KEY_PATH:-}" ] && [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ]; then
    export_args+=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  fi
fi
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$export_dir" \
  -exportOptionsPlist "$options" ${export_args[@]+"${export_args[@]}"} \
  > "$out/export.log" 2>&1 || { tail -30 "$out/export.log"; fail "export failed (log: $out/export.log)"; }
rm -f "$options"
[ -d "$app" ] || fail "the export has no Hashmark.app"

step "Checking the app"
codesign --verify --deep --strict --verbose=2 "$app" 2>&1 | tail -2
check_code() { # $1: code to check; $2: "sandboxed" or "unsandboxed"
  local details entitlements
  details=$(codesign -dvv "$1" 2>&1)
  grep -q '^Authority=Developer ID Application' <<<"$details" || fail "$1 isn't signed with Developer ID"
  grep -q 'flags=.*runtime' <<<"$details" || fail "$1 doesn't have the hardened runtime"
  grep -q '^Timestamp=' <<<"$details" || fail "$1 has no secure timestamp"
  entitlements=$(codesign -d --entitlements - --xml "$1" 2>/dev/null || true)
  grep -q 'get-task-allow' <<<"$entitlements" && fail "$1 has get-task-allow"
  if [ "$2" = sandboxed ]; then
    grep -q 'com.apple.security.app-sandbox' <<<"$entitlements" || fail "$1 should be sandboxed"
  else
    grep -q 'com.apple.security.app-sandbox' <<<"$entitlements" && fail "$1 shouldn't be sandboxed"
  fi
  echo "ok: ${1#"$export_dir"/} (Developer ID, hardened runtime, timestamp, $2)"
}
check_code "$app" unsandboxed
check_code "$app/Contents/Helpers/hashmark" unsandboxed
check_code "$app/Contents/Frameworks/HashmarkCore.framework" unsandboxed
for extension in "$app"/Contents/PlugIns/*.appex; do check_code "$extension" sandboxed; done
# The command runs (macOS would kill a binary whose signature or entitlements it refuses).
tool_version=$("$app/Contents/Helpers/hashmark" --version) || fail "the embedded hashmark doesn't run"
echo "ok: $tool_version"
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$app/Contents/Info.plist")
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$app/Contents/Info.plist")

step "Making Hashmark.dmg"
staging="$out/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/Hashmark.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname Hashmark -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$dmg" > "$out/hdiutil.log" 2>&1 \
  || { cat "$out/hdiutil.log"; fail "hdiutil failed"; }
rm -rf "$staging"

step "Signing the dmg"
if has_identity; then
  codesign --force --timestamp --sign "$identity" ${keychain_args[@]+"${keychain_args[@]}"} "$dmg"
  codesign --verify --verbose=2 "$dmg" 2>&1 | tail -1
elif [ "$notarize" = 0 ]; then
  echo "warning: no \"$identity\" identity in the keychain; the dmg is left unsigned" >&2
else
  fail "no \"$identity\" identity in the keychain to sign the dmg (set DEVELOPER_ID_IDENTITY)"
fi

summary() {
  ( cd "$out" && shasum -a 256 Hashmark.dmg > Hashmark.dmg.sha256 )
  step "Done: Hashmark $version ($build)"
  echo "$dmg"
  echo "sha256: $(cut -d' ' -f1 "$out/Hashmark.dmg.sha256")"
}

if [ "$notarize" = 0 ]; then
  echo "Stopped before notarizing (--no-notarize)."
  summary
  exit 0
fi

step "Notarizing (this waits for Apple)"
result="$out/notarytool.json"
xcrun notarytool submit "$dmg" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" \
  --wait --output-format json > "$result" || true
status=$(/usr/bin/plutil -extract status raw -o - "$result" 2>/dev/null || echo unknown)
submission=$(/usr/bin/plutil -extract id raw -o - "$result" 2>/dev/null || echo "")
echo "status: $status${submission:+ (submission $submission)}"
if [ "$status" != Accepted ]; then
  if [ -n "$submission" ]; then
    xcrun notarytool log "$submission" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" "$out/notarytool-log.json" || true
    echo "Apple's log: $out/notarytool-log.json" >&2
  fi
  fail "notarization wasn't accepted"
fi

step "Stapling"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

step "Gatekeeper"
spctl -a -t open --context context:primary-signature -v "$dmg"
# The app as a user gets it: from the mounted dmg.
mount=$(mktemp -d "${TMPDIR:-/tmp}/hashmark-dmg.XXXXXX")
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg" > /dev/null
trap 'hdiutil detach "$mount" -quiet 2>/dev/null || true; rmdir "$mount" 2>/dev/null || true' EXIT
spctl -a -vv "$mount/Hashmark.app"
hdiutil detach "$mount" -quiet
trap - EXIT
rmdir "$mount"

summary
