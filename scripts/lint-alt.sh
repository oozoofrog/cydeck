#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --locked ]]; then
    case "${1:-}" in
        "") export CYDECK_ALT_STRICT=0 ;;
        --strict) export CYDECK_ALT_STRICT=1 ;;
        *) echo "usage: scripts/lint-alt.sh [--strict]" >&2; exit 2 ;;
    esac
    exec eyebuild lock unit -- "$PWD/scripts/lint-alt.sh" --locked
fi
shasum -a 256 -c --quiet scripts/alt-lint/references.sha256
build=/Volumes/InternalFast/build/cydeck/unit
export TMPDIR=/Volumes/InternalFast/tmp/
export CYDECK_ALT_LINT="$PWD/dist/alt-lint"
mkdir -p "$CYDECK_ALT_LINT" "$build"
# SwiftPM removes its lockfile when the local Swiftal checkout is editable.
saved=$(mktemp "$build/alt-resolved.XXXXXX")
if [[ -f Package.resolved ]]; then cp Package.resolved "$saved"; fi
trap 'if [[ ! -e Package.resolved && -s "$saved" ]]; then cp "$saved" Package.resolved; fi; rm -f "$saved"' EXIT
swift test --build-path "$build" --no-parallel --filter 'AltComparisonTests|UpdateModelTests' >"$build/alt-lint.log" 2>&1 || {
    grep -E 'error:|issue at|failed after|Alt ·' "$build/alt-lint.log" | tail -18 | cut -c1-260 || true
    exit 1
}
grep -E 'Alt ·|Test run with' "$build/alt-lint.log"
