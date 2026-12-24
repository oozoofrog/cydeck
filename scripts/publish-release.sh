#!/bin/bash
# Publish the app and its update metadata together, then refresh the local broadcaster.
set -euo pipefail
tag="${1:?tag required}"
out="${2:?release directory required}"
notes="${3:?release notes file required}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
app="$out/Cydeck-${tag#v}-universal"
feed="$out/cydeck-update.json"
shasum -a 256 -c "$out/sha256.txt"
# Rebuild metadata from the staged app and recheck the public bridge before publishing.
python3 "$(dirname "$0")/release-manifest.py" "$app.dmg" "$out/stage/Cydeck.app/Contents/Info.plist" --check-tag "$tag" --check-server
gh release create "$tag" "$app.dmg" "$app.mcpb" "$feed" --verify-tag \
  --title "Cydeck $tag" --notes-file "$notes"
job="gui/$(id -u)/com.oozoofrog.cydeck.release-server"
if launchctl print "$job" >/dev/null 2>&1; then
  launchctl kill SIGUSR1 "$job"
fi
