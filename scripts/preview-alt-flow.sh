#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --locked ]]; then
    command -v ffmpeg >/dev/null || { echo 'ffmpeg is required' >&2; exit 1; }
    exec eyebuild lock unit -- "$PWD/scripts/preview-alt-flow.sh" --locked
fi

build=/Volumes/InternalFast/build/cydeck/unit
export TMPDIR=/Volumes/InternalFast/tmp/
out="$PWD/dist/alt-flow"
mkdir -p "$build"
d=$(mktemp -d "$build/alt-studies.XXXXXX")
# SwiftPM may drop the lockfile when using the editable Swiftal checkout.
if [[ -f Package.resolved ]]; then cp Package.resolved "$d/resolved"; fi
cleanup() {
    if [[ ! -e Package.resolved && -s "$d/resolved" ]]; then cp "$d/resolved" Package.resolved; fi
    rm -f "$d"/*.rgba "$d/resolved"
    rmdir "$d"
}
trap cleanup EXIT
export ALT_FLOW_STUDIES="$d"
swift test --build-path "$build" --no-parallel --filter 'AltFlowStudyTests' >"$build/alt-flow.log" 2>&1 || {
    grep -E 'error:|issue at|failed after|ALT study' "$build/alt-flow.log" | tail -16 | cut -c1-250 || true
    exit 1
}
grep -E 'ALT study|Test run with' "$build/alt-flow.log"
mkdir -p "$out"
encode=(-an -c:v libx264 -preset fast -crf 16 -pix_fmt yuv420p -movflags +faststart)
for name in descending ascending counterflow; do
    [[ $(stat -f %z "$d/$name.rgba") == 442368000 ]] || exit 1
    ffmpeg -v error -y -f rawvideo -pixel_format rgba -video_size 640x800 -framerate 24 \
        -i "$d/$name.rgba" -filter_complex \
        '[0:v]split[fg][base];[base]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[back];[back][fg]overlay=format=rgb:alpha=premultiplied[film]' \
        -map '[film]' "${encode[@]}" "$out/$name.mp4"
done
ffmpeg -v error -y -i "$out/descending.mp4" -i "$out/ascending.mp4" -i "$out/counterflow.mp4" \
    -filter_complex '[0:v][1:v][2:v]hstack=inputs=3' "${encode[@]}" "$out/comparison.mp4"
ffmpeg -v error -y -ss 4.25 -i "$out/comparison.mp4" \
    -vf 'fps=12,scale=792:330:flags=lanczos,split[a][b];[a]palettegen=reserve_transparent=0[p];[b][p]paletteuse=dither=none' \
    -loop -1 "$out/comparison.gif"
ffmpeg -v error -y -i "$out/comparison.mp4" -vf scale=1440:600:flags=lanczos \
    -an -c:v libx264 -crf 19 -preset fast -pix_fmt yuv420p -movflags +faststart "$out/preview.mp4"
ffmpeg -v error -y -ss 7.25 -i "$out/preview.mp4" -frames:v 1 "$out/comparison.png"
python3 - "$out" <<'PY'
import base64
import sys
from pathlib import Path
out = Path(sys.argv[1])
page = Path('scripts/alt-lint/flow.html').read_text()
for name in ['preview.mp4', 'comparison.png']:
    page = page.replace('__'+name+'__', base64.b64encode((out / name).read_bytes()).decode())
(out / 'index.html').write_text(page)
print(out / 'index.html')
PY
