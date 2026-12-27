#!/bin/bash
# Build, inside-out sign, notarize, staple (BOTH .app and .dmg), and Gatekeeper-verify
# a Universal (arm64 + x86_64) Cydeck release DMG from a clean git ref.
set -euo pipefail

REF="${1:?Usage: scripts/release-dmg.sh <git-ref> <output-dir>}"
OUT_DIR="${2:?Usage: scripts/release-dmg.sh <git-ref> <output-dir>}"
IDENTITY="${CYDECK_SIGN_IDENTITY:-670AE36017DF75E6282F167B3EC174FEE7CEDC68}"
ASC_HELPER="${CYDECK_ASC_HELPER:-$HOME/.agents/skills/app-store-release/scripts/asc_credentials.py}"

PROFILE="${CYDECK_PROVISIONING_PROFILE:?Set CYDECK_PROVISIONING_PROFILE to the Developer ID push profile}"
[[ "$PROFILE" = /* && -f "$PROFILE" ]] || { echo "Expected an absolute provisioning profile path" >&2; exit 1; }

mkdir -p "$OUT_DIR/src" "$OUT_DIR/tmp" "$OUT_DIR/stage" "$OUT_DIR/derived"
git archive "$REF" | tar -x -C "$OUT_DIR/src"
cd "$OUT_DIR/src"
ENTITLEMENTS=Cydeck/Cydeck-Release-APNs.entitlements
cp "$PROFILE" "$OUT_DIR/tmp/embedded.provisionprofile"
/usr/bin/security cms -D -i "$OUT_DIR/tmp/embedded.provisionprofile" -o "$OUT_DIR/tmp/profile.plist"
python3 -B - "$OUT_DIR/tmp/profile.plist" "$ENTITLEMENTS" "$IDENTITY" <<'PYTHON'
import datetime, hashlib, plistlib, sys
from pathlib import Path
profile, expected = (plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:3])
if (profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
        or not profile.get("ProvisionsAllDevices")
        or profile["TeamIdentifier"] != ["HY47J4787Q"]
        or any(profile["Entitlements"].get(k) != v for k, v in expected.items())
        or sys.argv[3].upper() not in {hashlib.sha1(c).hexdigest().upper() for c in profile["DeveloperCertificates"]}):
    raise SystemExit("Expected a current Cydeck production Developer ID profile matching the signing identity SHA-1")
PYTHON
python3 -B scripts/release-manifest.py --preflight Cydeck/Info.plist

echo "=== 1. Universal Release Build (arm64 + x86_64) via Xcode ==="
TMPDIR="$OUT_DIR/tmp" xcodebuild build \
  -project Cydeck.xcodeproj \
  -scheme Cydeck \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath "$OUT_DIR/derived"

echo "=== 2. Stage Universal Cydeck.app ==="
APP="$OUT_DIR/stage/Cydeck.app"
rm -rf "$APP"
ditto "$OUT_DIR/derived/Build/Products/Release/Cydeck.app" "$APP"
rm -f "$APP/Contents/Resources/Info.plist" "$APP/Contents/Resources/Cydeck-Release-APNs.entitlements"

VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
lipo -archs "$APP/Contents/MacOS/CydeckMenu"
lipo -archs "$APP/Contents/MacOS/cydeck"
for fw in "$APP/Contents/Frameworks/"*.framework; do
  name=$(basename "$fw" .framework)
  lipo -archs "$fw/$name"
done

echo "=== 3. Inside-Out Developer ID Signing ==="
if [ -d "$APP/Contents/Resources/Swiftal_SwiftalMetal.bundle" ]; then
  codesign --force --timestamp --sign "$IDENTITY" "$APP/Contents/Resources/Swiftal_SwiftalMetal.bundle"
fi
for fw in "$APP/Contents/Frameworks/"*.framework; do
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$fw"
done
codesign --force --options runtime --timestamp --identifier com.oozoofrog.cydeck.cli --sign "$IDENTITY" "$APP/Contents/MacOS/cydeck"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP/Contents/MacOS/CydeckMenu"
cp "$OUT_DIR/tmp/embedded.provisionprofile" "$APP/Contents/embedded.provisionprofile"
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
for arch in arm64 x86_64; do
  codesign -dv --arch "$arch" "$APP" 2>&1 | grep -E 'flags=.*runtime'
  codesign -d --arch "$arch" --entitlements - --xml "$APP" > "$OUT_DIR/tmp/signed.plist"
  python3 -B - "$ENTITLEMENTS" "$OUT_DIR/tmp/signed.plist" <<'PYTHON'
import plistlib, sys
from pathlib import Path
expected, actual = (plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:])
if expected != actual:
    raise SystemExit("Unexpected signed app entitlements")
PYTHON
done
codesign --verify --deep --strict --verbose=2 "$APP"
if [ -d "$APP/Contents/Resources/Swiftal_SwiftalMetal.bundle" ]; then
  codesign --verify --strict "$APP/Contents/Resources/Swiftal_SwiftalMetal.bundle"
fi

CLI_VER=$("$APP/Contents/MacOS/cydeck" version)
test "$VER" = "$CLI_VER"

echo "=== 4. Notarize & Staple Cydeck.app (so extracted .app carries offline ticket) ==="
APP_ZIP="$OUT_DIR/Cydeck-$VER-app.zip"
rm -f "$APP_ZIP"
ditto -c -k --keepParent "$APP" "$APP_ZIP"
python3 "$ASC_HELPER" exec --key team-admin -- \
  /bin/sh -c 'xcrun notarytool submit "$1" --key "$ASC_KEY_FILEPATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait' _ "$APP_ZIP"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
syspolicy_check distribution "$APP"

echo "=== 5. Package, Sign, Notarize & Staple Universal DMG ==="
DMG_ROOT="$OUT_DIR/dmg-root"
rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT"
ditto "$APP" "$DMG_ROOT/Cydeck.app"
ln -s /Applications "$DMG_ROOT/Applications"
DMG="$OUT_DIR/Cydeck-$VER-universal.dmg"
rm -f "$DMG"
hdiutil create -volname "Cydeck $VER" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
codesign --verify --strict --verbose=2 "$DMG"
python3 "$ASC_HELPER" exec --key team-admin -- \
  /bin/sh -c 'xcrun notarytool submit "$1" --key "$ASC_KEY_FILEPATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait' _ "$DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"

echo "=== 6. Final Gatekeeper & Stapled App Verification Inside DMG ==="
spctl -a -t open --context context:primary-signature -v "$DMG"
MNT="$OUT_DIR/mnt"
rm -rf "$MNT"
mkdir -p "$MNT"
hdiutil attach "$DMG" -mountpoint "$MNT" -nobrowse -readonly
trap 'hdiutil detach "$MNT" 2>/dev/null || true' EXIT
xcrun stapler validate "$MNT/Cydeck.app"
syspolicy_check distribution "$MNT/Cydeck.app"
spctl -a -t exec -vv "$MNT/Cydeck.app"
hdiutil detach "$MNT"
trap - EXIT

echo "=== 7. Package the signed CLI for local MCP clients ==="
python3 scripts/package-mcpb.py "$APP" "$OUT_DIR"
MCPB="$OUT_DIR/Cydeck-$VER-universal.mcpb"
# For macOS 26+ CYDECK_BRIDGE_TAG identifies the already published 14-compatible release.
python3 scripts/release-manifest.py "$DMG" "$APP/Contents/Info.plist"
FEED="$OUT_DIR/cydeck-update.json"
shasum -a 256 "$DMG" "$MCPB" "$FEED" | tee "$OUT_DIR/sha256.txt"
echo "Attach all three files to the GitHub release: $DMG $MCPB $FEED"
