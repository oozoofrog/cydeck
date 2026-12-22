#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --locked ]]; then
    command -v ffmpeg >/dev/null || { echo 'ffmpeg is required' >&2; exit 1; }
    exec eyebuild lock unit -- "$PWD/scripts/preview-alt-glyphs.sh" --locked
fi

build=/Volumes/InternalFast/build/cydeck/unit
export TMPDIR=/Volumes/InternalFast/tmp/
mkdir -p "$build"
d=$(mktemp -d "$build/alt-glyphs.XXXXXX")
out="$d/encoded"
mkdir -p "$out"
# The editable Swiftal checkout can make SwiftPM drop the lockfile.
if [[ -f Package.resolved ]]; then cp Package.resolved "$d/resolved"; fi
cleanup() {
    if [[ ! -e Package.resolved && -s "$d/resolved" ]]; then cp "$d/resolved" Package.resolved; fi
    rm -rf "$d"
}
trap cleanup EXIT

xcrun -sdk macosx metal -mmacosx-version-min=14.0 -c scripts/alt-lint/Glyphs.metal -o "$d/Glyphs.air"
xcrun -sdk macosx metallib "$d/Glyphs.air" -o "$d/Glyphs.metallib"
ALT_GLYPH_STUDIES="$d" swift test --no-parallel --build-path "$build" \
    --filter 'AltGlyphStudyTests|AltFlowStudyTests' >"$build/alt-glyphs.log" 2>&1 || {
    tail -30 "$build/alt-glyphs.log" >&2
    exit 1
}
grep -E 'Glyph study|Test run with' "$build/alt-glyphs.log"
if [[ ! -e Package.resolved && -s "$d/resolved" ]]; then cp "$d/resolved" Package.resolved; fi

encode=(-an -c:v libx264 -crf 14 -preset fast -pix_fmt yuv420p -movflags +faststart)
for name in smooth step relay; do
    [[ $(stat -f %z "$d/$name.gray") == 614400000 ]] || exit 1
    # Source masks are strictly binary. Keep the transparent master at full size.
    ffmpeg -v error -y -f rawvideo -pixel_format gray -video_size 1280x1600 -framerate 30 \
        -i "$d/$name.gray" -loop 1 -framerate 30 -i "$d/his.png" -filter_complex "
        [0:v]split[ink][mask];
        [ink]format=rgb24,lutrgb=r=val:g=val*43/255:b=val*65/255[red];
        [red][mask]alphamerge,format=rgba,split=4[master][a][b][c];
        [a]trim=end_frame=90,setpts=PTS-STARTPTS[whole];
        [b]trim=start_frame=90:end_frame=210,setpts=PTS-STARTPTS,crop=160:200:664:392,scale=1280:1600:flags=neighbor[zoom];
        [c]trim=start_frame=210,setpts=PTS-STARTPTS[end];
        [whole][zoom][end]concat=n=3:v=1:a=0[front];
        [1:v]scale=1280:1600:flags=lanczos,format=rgb24,lutrgb=r=9:g=12:b=20:enable='lt(n,210)'[back];
        [back][front]overlay=format=rgb:shortest=1[film]" \
        -map '[master]' -an -c:v qtrle -pix_fmt argb "$out/$name-alpha.mov" \
        -map '[film]' "${encode[@]}" "$out/$name.mp4"
done

ffmpeg -v error -y -i "$out/smooth.mp4" -i "$out/step.mp4" -i "$out/relay.mp4" \
    -i "$d/titles.png" -filter_complex "
    [0:v]scale=640:800:flags=lanczos[a];[1:v]scale=640:800:flags=lanczos[b];[2:v]scale=640:800:flags=lanczos[c];
    [a][b][c]hstack=inputs=3,pad=1920:888:0:88[figures];[figures][3:v]overlay=0:0:repeatlast=1,drawbox=x=638:y=88:w=4:h=800:color=0x292f3b:t=fill,drawbox=x=1278:y=88:w=4:h=800:color=0x292f3b:t=fill" \
    "${encode[@]}" "$out/comparison.mp4"
# A smaller 9-column detail, half speed, for following a single stroke on a phone.
ffmpeg -v error -y -ss 3 -t 2.6 -i "$out/smooth-alpha.mov" \
    -ss 3 -t 2.6 -i "$out/step-alpha.mov" -ss 3 -t 2.6 -i "$out/relay-alpha.mov" \
    -i "$d/titles.png" -filter_complex "
    [0:v]crop=64:80:732:482[a];[1:v]crop=64:80:732:482[b];[2:v]crop=64:80:732:482[c];
    [a][b][c]hstack=inputs=3,alphaextract,format=rgb24,lutrgb=r=9+val*246/255:g=12+val*31/255:b=20+val*45/255,
    scale=960:400:flags=neighbor,pad=960:444:0:44,drawbox=x=319:y=44:w=2:h=400:color=0x34394A:t=fill,
    drawbox=x=639:y=44:w=2:h=400:color=0x34394A:t=fill[figures];
    [3:v]scale=960:44[title];[figures][title]overlay=format=rgb:repeatlast=1,setpts=2*PTS,fps=15,
    split[clip][src];[src]palettegen=max_colors=64:reserve_transparent=0[p];[clip][p]paletteuse=dither=none" \
    -loop 0 "$out/detail.gif"

# Compare the decoded master against every byte of the Metal coverage mask.
for name in smooth step relay; do
    ffmpeg -v error -xerror -i "$out/$name-alpha.mov" -vf alphaextract -f rawvideo -pix_fmt gray - \
        | shasum -a 256 >"$d/decoded.sha"
    shasum -a 256 <"$d/$name.gray" | cmp - "$d/decoded.sha"
done
mkdir -p dist/alt-glyphs
mv "$out"/* dist/alt-glyphs/
echo "$PWD/dist/alt-glyphs/comparison.mp4"
