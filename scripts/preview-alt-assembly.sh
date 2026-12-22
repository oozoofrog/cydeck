#!/bin/bash
# Record actual Metal frames and synth cues without opening or replacing an app.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null || {
    echo "ffmpeg and ffprobe are required" >&2
    exit 1
}
build=/Volumes/InternalFast/build/cydeck/unit
export TMPDIR=/Volumes/InternalFast/tmp/
mkdir -p "$build"
work=$(mktemp -d "$build/alt-assembly.XXXXXX")
log="$work/alt-assembly.log"
out="${ALT_ASSEMBLY_OUT:-$PWD/dist/alt-assembly}"
cleanup() {
    if [[ ! -e Package.resolved && -s "$work/resolved" ]]; then cp "$work/resolved" Package.resolved; fi
    rm -rf "$work"
}
trap cleanup EXIT
if [[ -f Package.resolved ]]; then cp Package.resolved "$work/resolved"; fi
# Compare only the surface mask. Both frames use the same live panel at 24 s.
if [[ ${1:-} == --surface ]]; then
    mkdir -p "$out"
    eyebuild lock unit -- env ALT_LIVE_CHECK="$work" swift test --no-parallel --build-path "$build" \
        --filter 'onlyExposedPlanesCanBridgeTheGlyphs|realPanelAndHUDHoldOnlyTheCyberpunkForeground' >"$log" 2>&1 || {
        grep -E 'error:|issue at|failed after' "$log" | head -12 | cut -c1-240 >&2 || true
        exit 1
    }
    ffmpeg -nostdin -v error -y -i "$work/cydeck-panel-control.png" -i "$work/cydeck-panel-held.png" \
        -filter_complex '[0:v][1:v]hstack=inputs=2,crop=1520:946:0:260,split[fg][base];[base]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[back];[back][fg]overlay=format=rgb,format=rgb24[pair]' \
        -map '[pair]' -frames:v 1 -update 1 "$out/cydeck-surface.png"
    echo "$out/cydeck-surface.png"
    exit 0
fi
# Optional, uninterrupted wait. Keep original cadence and use the first
# 3.5 s for a detail view without a click, convergence or transition.
if [[ ${1:-} == --hold ]]; then
    out="${ALT_ASSEMBLY_OUT:-$PWD/dist/alt-afterglow}"
    mkdir -p "$out"
    eyebuild lock unit -- env ALT_AFTERGLOW_VIDEO="$work/hold.bgra" \
        swift test --no-parallel --build-path "$build" --filter 'AltAbsorptionTests' >"$log" 2>&1 || {
        grep -E 'error:|issue at|failed after' "$log" | head -12 | cut -c1-240 >&2 || true
        exit 1
    }
    ffmpeg -nostdin -v error -y -f rawvideo -pixel_format bgra -video_size 760x1520 -framerate 48 \
        -i "$work/hold.bgra" -filter_complex \
        '[0:v]crop=760:852:0:224,split[fg][base];[base]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[back];[back][fg]overlay=format=rgb:alpha=premultiplied,format=yuv420p,split[main][detail];[detail]trim=end_frame=168,crop=436:576:304:128,setpts=2*(PTS-STARTPTS)[slow]' \
        -map '[main]' -c:v libx264 -preset fast -crf 12 -threads 4 -movflags faststart "$work/Hold.mp4" \
        -map '[slow]' -r 24 -c:v libx264 -preset fast -crf 11 -threads 4 -movflags faststart "$work/Detail.mp4"
    for label in Hold Detail; do
        count=720
        if [[ $label == Detail ]]; then count=168; fi
        [[ $(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$work/$label.mp4") == "$count" ]]
        mv "$work/$label.mp4" "$out/$label.mp4"
        echo "$out/$label.mp4"
    done
    exit 0
fi
eyebuild lock unit -- env ALT_ABSORPTION_VIDEO="$work" ALT_CONVERGENCE_VIDEO="$work/Slow.bgra" ALT_FORMATION_VIDEO="$work/Formation.bgra" CYDECK_UPDATE_AUDIO_EXPORT="$work" \
    swift test --no-parallel --build-path "$build" --filter 'AltAbsorptionTests|GravityTests' >"$log" 2>&1 || {
    grep -E 'error:|issue at|failed after' "$log" | head -12 | cut -c1-240 >&2 || true
    tail -12 "$log" | cut -c1-240 >&2
    exit 1
}

# The capture clicks at 14.5 s and uses a deterministic replacement interval.
# Composite only the movie on a dark surface. The actual windows keep their alpha.
ffmpeg -v error -y -i "$work/absorb.wav" -i "$work/burst.wav" -filter_complex \
    '[0:a]apad=whole_dur=21[bed];[1:a]adelay=17000:all=1[boom];[bed][boom]amix=inputs=2:normalize=0:duration=first,volume=1.25' \
    -c:a aac -b:a 192k "$work/release.m4a"
mkdir -p "$out"
render_clip() {
    local name=$1 label=$2 dims
    dims=$(awk -v key="$name" '$1 == "ALT" && $2 == "live" && $3 == key {print $4}' "$log")
    [[ $dims == *x* ]]
    ffmpeg -nostdin -y -v error -f rawvideo -pixel_format bgra -video_size "$dims" -framerate 24 \
        -i "$work/$name.bgra" -i "$work/release.m4a" -filter_complex \
        '[0:v]split[fg][base];[base]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[back];[back][fg]overlay=format=rgb:alpha=premultiplied,format=yuv420p[main]' \
        -map '[main]' -map 1:a:0 -c:a copy -c:v libx264 -preset fast -crf 13 -threads 5 -movflags faststart \
        "$work/$label.mp4"
    [[ $(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$work/$label.mp4") == 504 ]]
    # The review still uses the same dark background as the film. Keep
    # the alpha captures in the test harness for pixel comparisons only.
    ffmpeg -nostdin -v error -y -ss 10 -i "$work/$label.mp4" -frames:v 1 -update 1 "$work/$label.png"
    mv "$work/$label.png" "$out/$label.png"
    mv "$work/$label.mp4" "$out/$label.mp4"
    echo "$out/$label.mp4"
}
# The panel is sampled at 96 Hz for this silent, quarter-speed close-up.
dims=$(awk '$1 == "ALT" && $2 == "live" && $3 == "cydeck" {print $4}' "$log")
[[ $dims == 760x1520 ]]
for label in Formation Slow; do
    ffmpeg -nostdin -y -v error -f rawvideo -pixel_format bgra -video_size "$dims" -framerate 24 \
        -i "$work/$label.bgra" -filter_complex \
        '[0:v]crop=760:852:0:224,split[fg][base];[base]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[back];[back][fg]overlay=format=rgb:alpha=premultiplied,format=yuv420p[main]' \
        -map '[main]' -c:v libx264 -preset fast -crf 11 -threads 5 -movflags faststart "$work/$label.mp4"
    [[ $(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of csv=p=0 "$work/$label.mp4") == 240 ]]
    mv "$work/$label.mp4" "$out/$label.mp4"
    echo "$out/$label.mp4"
done

render_clip cydeck Cydeck
render_clip cydeck-hud HUD
