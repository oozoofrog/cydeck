#!/bin/bash
# Starts an interactive development preview for paired devices. Close the window to stop sharing.
set -euo pipefail
cd "$(dirname "$0")/.."
build=/Volumes/InternalFast/build/cydeck/preview
eyebuild lock "cydeck-preview" -- swift build --package-path Previews --build-path "$build" --product CydeckPreview
echo "Sharing the Cydeck preview with paired Design Studio devices. Close its window to stop." >&2
exec "$build/debug/CydeckPreview" --share
