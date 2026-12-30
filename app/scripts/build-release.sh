#!/bin/bash
# Build, test, sign, notarize and stage Error.app/DMG. macOS only.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
mode=release
out=""
while (( $# )); do
    case "$1" in
        --output) [[ $# -ge 2 ]] || { echo "Missing --output path" >&2; exit 2; }; out="$2"; shift 2;;
        --development) mode=development; shift;;
        -h|--help) echo "Usage: $0 --output DIRECTORY [--development]"; echo "Release requires ERROR_SIGN_IDENTITY and ERROR_NOTARY_PROFILE."; exit 0;;
        *) echo "Unknown option: $1" >&2; exit 2;;
    esac
done
[[ -n "$out" ]] || { echo "Specify --output DIRECTORY" >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo "Error releases must build on macOS" >&2; exit 2; }
mkdir -p "$out"; out="$(cd "$out" && pwd -P)"
version="$(awk -F' = ' '$1=="MARKETING_VERSION"{print $2}' "$ROOT/Version.xcconfig")"
build="$(awk -F' = ' '$1=="CURRENT_PROJECT_VERSION"{print $2}' "$ROOT/Version.xcconfig")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]] || { echo "Invalid version metadata" >&2; exit 2; }
PYTHON="${ERROR_PYTHON:-python3}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/error-build.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export NSUnbufferedIO=YES
project="$ROOT/Error.xcodeproj"
entitlements="$ROOT/Error/Error.entitlements"
if [[ "$mode" == development ]]; then
    echo "Building native Debug app"
    xcodebuild -project "$project" -scheme Error -configuration Debug -derivedDataPath "$tmp/derived" CODE_SIGNING_ALLOWED=NO build
    app="$tmp/derived/Build/Products/Debug/Error.app"
    codesign --force --sign - --entitlements "$entitlements" "$app"
    "$app/Contents/MacOS/Error" --self-test
    [[ ! -e "$out/Error.app" ]] || { echo "Development app already exists: $out/Error.app" >&2; exit 1; }
    ditto "$app" "$out/Error.app"
    echo "Development app: $out/Error.app (not notarized)"
    exit 0
fi

[[ "${ERROR_SPARKLE_PUBLISH:-}" == 1 ]] || { echo "Use the updated Sparkle-aware watch-updates.sh (1.1.0+) to build the release." >&2; exit 1; }
identity="${ERROR_SIGN_IDENTITY:?Set ERROR_SIGN_IDENTITY to a Developer ID Application identity}"
profile="${ERROR_NOTARY_PROFILE:?Set ERROR_NOTARY_PROFILE to an existing Keychain notarytool profile}"
name="Error-${version}-universal.dmg"
[[ ! -e "$out/$name" && ! -e "$out/$name.sha256" ]] || { echo "Output already exists; use a fresh build directory" >&2; exit 1; }
# Select a Developer ID identity only (by SHA-1 fingerprint or exact common name).
security find-identity -v -p codesigning | "$PYTHON" -c '
import re,sys
identity=sys.argv[1]
rows=re.findall(r"([A-Fa-f0-9]{40}) \"(Developer ID Application: [^\"]+)\"",sys.stdin.read())
if not any(identity.upper()==h.upper() or identity==n for h,n in rows):
    raise SystemExit("Developer ID Application identity not found in the current user Keychain")
' "$identity"
xcrun notarytool history --keychain-profile "$profile" >/dev/null
# Keep the release identity/cache outside temporary source staging.
state="${ERROR_RELEASE_STATE:-$ROOT/../.error-release}"
sparkle_work="$tmp/sparkle"
"$PYTHON" "$ROOT/scripts/sparkle-release.py" prepare --work "$sparkle_work" --state "$state" --previous-version "${ERROR_PREVIOUS_SPARKLE_VERSION:-}"
sparkle_framework="$(cat "$sparkle_work/framework-path.txt")"
sparkle_parent="$(dirname "$sparkle_framework")"
echo "Building Error v$version ($build), universal arm64 + x86_64, with Sparkle"
xcodebuild -project "$project" -scheme Error -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$tmp/derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=ERROR_SPARKLE' \
    "FRAMEWORK_SEARCH_PATHS=\"$sparkle_parent\"" 'OTHER_LDFLAGS=-framework Sparkle' build
app="$tmp/derived/Build/Products/Release/Error.app"
exe="$app/Contents/MacOS/Error"
[[ -x "$exe" ]] || { echo "Missing built executable" >&2; exit 1; }
# Apple lipo consumes every argument following -verify_arch as an architecture.
echo "Verifying Error.app architectures (arm64 and x86_64)"
if ! xcrun lipo "$exe" -verify_arch arm64 x86_64; then
    echo "Universal binary check failed for $exe" >&2
    xcrun lipo "$exe" -info >&2 || true
    exit 1
fi
echo "Verified arm64 and x86_64"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" == com.sylwesterdigital.error ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" == "$version" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" == "$build" ]]
# Embed the official universal Sparkle framework and sign nested code first.
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle_framework" "$app/Contents/Frameworks/Sparkle.framework"
cp "$sparkle_work/Sparkle-LICENSE.txt" "$app/Contents/Resources/Sparkle-LICENSE.txt"
sparkle="$app/Contents/Frameworks/Sparkle.framework"
"$PYTHON" "$ROOT/scripts/sparkle-release.py" plist --work "$sparkle_work" --plist "$app/Contents/Info.plist"
xcrun lipo "$sparkle/Versions/B/Sparkle" -verify_arch arm64 x86_64
# The app is not sandboxed. Sparkle's standalone XPC services are optional;
# remove unused ones as recommended by Sparkle to reduce bundle surface.
rm -rf "$sparkle/Versions/B/XPCServices"
[[ ! -L "$sparkle/XPCServices" ]] || rm "$sparkle/XPCServices"
for helper in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app"; do
    [[ -e "$helper" ]] || { echo "Missing Sparkle helper: $helper" >&2; exit 1; }
    codesign --force --sign "$identity" --options runtime --timestamp "$helper"
done
codesign --force --sign "$identity" --options runtime --timestamp "$sparkle"
codesign --force --sign "$identity" --options runtime --timestamp --entitlements "$entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
echo "Running native Metal and MP4/AAC smoke test"
"$exe" --self-test
# Keep a symbol archive locally for debugging crash reports (not distributed in DMG).
if [[ -d "$tmp/derived/Build/Products/Release/Error.app.dSYM" ]]; then
    ditto -c -k --keepParent "$tmp/derived/Build/Products/Release/Error.app.dSYM" "$out/Error-${version}.dSYM.zip"
fi
notarize() {
    local file="$1" log="$2" rc=0
    echo "Submitting $(basename "$file") to Apple notarization"
    xcrun notarytool submit "$file" --keychain-profile "$profile" --wait --output-format json > "$log" || rc=$?
    if ! "$PYTHON" -c 'import json,sys; j=json.load(open(sys.argv[1])); print("Notarization:",j.get("status"),j.get("id")); sys.exit(0 if j.get("status")=="Accepted" else 1)' "$log"; then
        local id
        id="$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$log" 2>/dev/null || true)"
        if [[ -n "$id" ]]; then xcrun notarytool log "$id" --keychain-profile "$profile" > "$log.details.json" || true; fi
        echo "Notarization rejected or incomplete; see $log" >&2; return 1
    fi
    [[ "$rc" == 0 ]] || { echo "notarytool returned $rc" >&2; return 1; }
}
# Staple app as well as DMG, so the copied application has its own offline ticket.
ditto -c -k --keepParent "$app" "$tmp/Error-app.zip"
notarize "$tmp/Error-app.zip" "$out/notary-app.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose=2 "$app"
mkdir "$tmp/dmg-root"
ditto "$app" "$tmp/dmg-root/Error.app"
ln -s /Applications "$tmp/dmg-root/Applications"
hdiutil create -volname "Error $version" -srcfolder "$tmp/dmg-root" -format UDZO -fs HFS+ "$tmp/$name"
codesign --force --sign "$identity" --timestamp "$tmp/$name"
codesign --verify --verbose=2 "$tmp/$name"
notarize "$tmp/$name" "$out/notary-dmg.json"
xcrun stapler staple "$tmp/$name"
xcrun stapler validate "$tmp/$name"
spctl --assess --type open --context context:primary-signature --verbose=2 "$tmp/$name"
hdiutil verify "$tmp/$name"
# The checksums are generated after stapling (the file has changed).
mv "$tmp/$name" "$out/$name"
(cd "$out"; shasum -a 256 "$name" > "$name.sha256")
# Sparkle receives a ZIP of the exact notarized and stapled application.
"$PYTHON" "$ROOT/scripts/sparkle-release.py" finalize --work "$sparkle_work" --app "$app" \
    --notes "$ROOT/RELEASE_NOTES.md" --output "$out" --version "$version" --build "$build"
echo "Signed and notarized: $out/$name"
