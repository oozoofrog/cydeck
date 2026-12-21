#!/bin/bash
# Starts an interactive development preview for paired devices. Close the window to stop sharing.
set -euo pipefail
cd "$(dirname "$0")/.."
build=/Volumes/InternalFast/build/cydeck/preview
eyebuild lock "cydeck-preview" -- xcodebuild build \
  -project Cydeck.xcodeproj \
  -scheme CydeckPreview \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$build"
echo "Sharing the Cydeck preview with paired Design Studio devices. Close its window to stop." >&2
exec "$build/Build/Products/Debug/CydeckPreview.app/Contents/MacOS/CydeckPreview" --share
