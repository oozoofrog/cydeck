#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${1:-} != --locked ]]; then
    exec eyebuild lock unit -- "$PWD/scripts/lint-alt-hands.sh" --locked "$@"
fi
shift
models=E
flags=()
regression=0
whole=0
for arg in "$@"; do
    case $arg in
        --compare) models=EBC ;;
        --whole) whole=1 ;;
        --strict) flags+=(--strict) ;;
        --regression) regression=1 ;;
        *) echo "usage: scripts/lint-alt-hands.sh [--compare | --whole] [--strict] [--regression]" >&2; exit 2 ;;
    esac
done
root=$PWD
tools=$root/scripts/hand-lint
dest=$root/dist/alt-hands
if [[ $models == E ]]; then dest=$root/dist/alt-hands-current; fi
if [[ $whole == 1 ]]; then
    models=EAHCQD
    dest=$root/dist/alt-whole-hands
    export CY_WHOLE=1
fi
unit=/Volumes/InternalFast/build/cydeck/unit
test -d /Volumes/InternalFast || exit 1
mkdir -p "$unit"
scratch=$(mktemp -d "$unit/hand-lint.XXXXXX")
trap 'cd "$root"; /usr/bin/trash "$scratch"' EXIT
export PYTHONDONTWRITEBYTECODE=1
sourceDir=${HAND_SOURCE:-$scratch/makehuman}
swiftal=${HAND_SWIFTAL:-$root/Packages/swiftal}
if [[ ! -f $swiftal/Package.swift ]]; then
    echo "Point HAND_SWIFTAL to the Swiftal checkout used by the app." >&2; exit 1
fi
swiftal=$(cd "$swiftal" && pwd -P)
if [[ -z ${HAND_SOURCE:-} ]]; then
    mkdir -p "$sourceDir"
    base=https://raw.githubusercontent.com/makehumancommunity/makehuman/a8bc2d54ff0ac92e78ff71431b1023eda42bf482/makehuman/data
    for file in 3dobjs/base.obj rigs/default.mhskel rigs/default_weights.mhw \
        targets/macrodetails/{african,asian,caucasian}-female-young.target; do
        curl -fsSL --retry 2 "$base/$file" -o "$sourceDir/${file##*/}"
    done
fi
sourceDir=$(cd "$sourceDir" && pwd -P)
(cd "$sourceDir" && shasum --quiet -a 256 -c "$tools/sources.sha256")
if [[ -n ${HAND_PYTHON:-} ]]; then
    py=("$HAND_PYTHON")
else
    py=(uv run --no-project --python 3.12.16 --with numpy==2.5.5 --with scipy==1.18.1 python)
fi
stage=$scratch/clone
mkdir -p "$stage/scripts"
cp -R Sources Tests Resources "$stage/"
cp "$tools/HandProbe.swift" "$stage/Tests/CydeckMenuTests/"
# Run exclusively on the isolated package, including SwiftPM resolution.
"${py[@]}" - "$stage" "$swiftal" <<'PY'
from pathlib import Path
import json, re, sys
body,changes = re.subn(r'\.package\(url: "https://github.com/oozoofrog/Swiftal.git", exact: "[^"]+"\)',
    lambda _: '.package(path: '+json.dumps(sys.argv[2],ensure_ascii=False)+')', Path("Package.swift").read_text())
if changes!=1: raise ValueError("Review package dependency before probing")
(Path(sys.argv[1])/"Package.swift").write_text(body)
PY
cd "$stage"
for ((i=0; i<${#models}; i++)); do
    id=${models:$i:1}
    cp "$root"/Sources/CydeckMenu/{UpdateOffering,UpdateRelief}.swift Sources/CydeckMenu/
    cp "$root/scripts/build-alt-model.py" scripts/
    glb=$root/Sources/CydeckMenu/Resources/Alt.glb
    generate=()
    # Only E consumes the shipping sources verbatim. Historical poses
    # start from the original C guide and never alter the working tree.
    if [[ $id != E ]]; then
        git apply "$tools/pose-control.diff"
        case "$id" in
            A|B|H) git apply -R "$tools/candidate.diff" ;;
        esac
        if [[ $id == B ]]; then
            git apply "$tools/earlier.diff"
            glb=$root/dist/alt-finger-review/Alt.glb
        else
            generate+=(--new)
        fi
    fi
    case "$id" in
        H) "${py[@]}" "$tools/elongate.py" scripts/build-alt-model.py "$scratch/A" .50 ;;
        Q) "${py[@]}" "$tools/elongate.py" scripts/build-alt-model.py "$scratch/C" .25 ;;
        D) "${py[@]}" "$tools/elongate.py" scripts/build-alt-model.py "$scratch/C" .50 ;;
    esac
    echo "Hand $id"
    "${py[@]}" "$tools/prepare.py" scripts/build-alt-model.py "$sourceDir" "$glb" "$scratch/$id" ${generate[@]+"${generate[@]}"}
    cp "$scratch/$id/Alt.glb" Sources/CydeckMenu/Resources/
    tests='HandProbe|OfferingTests'
    if [[ $whole == 1 ]]; then tests=HandProbe; fi
    if [[ $id == E && $regression == 1 ]]; then
        tests="HandProbe|$(cat "$tools/regression.filter")"
    fi
    CY_HAND="$scratch/$id" swift test --no-parallel --build-path "$scratch/cache" --filter "$tests" > "$scratch/$id.log" 2>&1 || {
        grep -E 'error:|recorded an issue|failed after' "$scratch/$id.log" | head -16 | cut -c1-230 || true
        tail -6 "$scratch/$id.log"; exit 1
    }
    tail -1 "$scratch/$id.log"
done
cd "$root"
report=report
if [[ $whole == 1 ]]; then report=whole; fi
"${py[@]}" "$tools/$report.py" "$scratch" "$dest" "$models" ${flags[@]+"${flags[@]}"}
echo "$dest/index.html"

