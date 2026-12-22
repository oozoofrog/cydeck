"""Single-file offline review, portable raw measurements, and a dark contact sheet."""

import base64
import csv
import json
import shutil
import subprocess
import sys
from pathlib import Path

import numpy as np
from fixtures import controls
from measure import BONES, KEYS, NAMES, SIZES, frame_stats, frames, hand, roll_study
from rules import assess

HERE = Path(__file__).parent


def native(x):
    if isinstance(x, np.ndarray):
        return x.round(6).tolist() if x.dtype.kind == "f" else x.tolist()
    if isinstance(x, np.generic):
        return x.item()
    raise TypeError(type(x))


def dumps(x):
    return json.dumps(
        x, default=native, allow_nan=False, ensure_ascii=False, separators=(",", ":")
    )


def sheet(inputs, output):
    # Composite before scaling. PNGs from AppKit contain straight alpha.
    cmd = ["ffmpeg", "-nostdin", "-v", "error", "-y"]
    graph, panels = [], []
    for i, p in enumerate(inputs):
        cmd.extend(["-i", str(p)])
        graph.append(f"[{i}:v]crop=548:302:106:692,split[img{i}][base{i}]")
        graph.append(
            f"[base{i}]format=rgb24,drawbox=x=0:y=0:w=iw:h=ih:c=0x020307:t=fill[bg{i}]"
        )
        graph.append(
            f"[bg{i}][img{i}]overlay=format=rgb,format=rgb24,pad=iw:ih+3:0:0:color=0x253044[p{i}]"
        )
        panels.append(f"[p{i}]")
    graph.append(
        "".join(panels)
        + (f"vstack=inputs={len(inputs)}," if len(inputs) > 1 else "")
        + "scale=822:-1:flags=lanczos[out]"
    )
    subprocess.run(
        cmd
        + [
            "-filter_complex",
            ";".join(graph),
            "-map",
            "[out]",
            "-frames:v",
            "1",
            "-update",
            "1",
            str(output),
        ],
        check=True,
    )


def spreadsheet(data, dst):
    with open(dst / "measurements.csv", "w", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(
            [
                "모델",
                "화면 쪽",
                "손가락",
                "마디",
                "기준 길이",
                "자세 전",
                "3D 길이",
                "투영 길이 pt",
                "직교 길이 비",
                "시작 깊이",
                "끝 깊이",
                "시작 배율",
                "끝 배율",
                "너비",
                "두께",
                "투영 너비 pt",
                "단면적 비",
                "부피 추정비",
                "유효 단면 수",
                "굽힘 °",
                "회전·벌림 °",
                "IK 잔차",
                "가림 %",
                "중지보다 중앙으로 나온 거리 pt",
                "손끝 X pt",
                "손끝 Y pt",
            ]
        )
        for model, v in data.items():
            scale = v["config"]["cydeck-panel380"]["scale"]
            for side in "LR":
                a = v[side]
                frame = a["frames"]["cydeck-panel380"]
                for i, d in enumerate(a["digits"]):
                    for j, l in enumerate(d["length"]):
                        values = [
                            d["ref"][j],
                            d["rest"][j],
                            l,
                            d["screen"][j] * scale,
                            d["shortening"][j],
                            *d["depth"][j : j + 2],
                            *d["magnification"][j : j + 2],
                            *d["sections"][j, 1, :2],
                            d["sections"][j, 1, 3] * scale,
                            d["areaRatio"][j],
                            d["volumeRatio"][j],
                            d["samples"][j],
                            d["angles"][j],
                            d["splay"],
                            d["rms"],
                            100 * d["hidden"],
                            frame["reach"][i],
                            *frame["tips"][i],
                        ]
                        w.writerow(
                            [
                                model,
                                side,
                                NAMES[i],
                                BONES[j if i else 2 * j],
                                *[round(float(x), 5) for x in values],
                            ]
                        )


def run(root, dst, models):
    dst.mkdir(exist_ok=True, parents=True)
    report, graphics, photos = {}, {}, {}
    tests = None
    for key in models:
        p = root / key
        v = report[key] = {"sha": (p / "sha256").read_text(), "config": {}}
        graphics[key] = {}
        for side in "LR":
            a, m = hand(p, side)
            a["rollStudy"] = roll_study(m, side)
            if not np.allclose(
                a["rollStudy"][0][3:],
                [d["hidden"] for d in a["digits"][3:]],
                atol=0.002,
            ):
                raise ValueError("Roll control and app-camera occlusion differ")
            v[side] = a
            graphics[key][side] = m
            a["frames"] = {}
            if tests is None:
                tests = controls(a, m)
        for theme in KEYS:
            for size in SIZES:
                label = theme + "-" + size
                config, images = frames(p, label)
                if key != models[0]:
                    first = report[models[0]]["config"][label]
                    for prop in config:
                        if not np.allclose(
                            config[prop], first[prop], rtol=0, atol=0.0001
                        ):
                            raise ValueError(
                                f"unmatched camera or viewport: {key} {label} {prop}"
                            )
                if not np.any(images[0]) or not np.all(np.isfinite(images[0])):
                    raise ValueError("missing Metal frame: " + label)
                v["config"][label] = config
                for side in "LR":
                    a = v[side]
                    a["frames"][label] = frame_stats(
                        a, graphics[key][side], config, images
                    )
        for side in "LR":
            a = v[side]
            a["findings"] = assess(a, a["frames"])
            print(
                key,
                side,
                f"ring Δarea {a['digits'][3]['areaRatio'][-1] - 1:.1%}, "
                f"pinky hidden {a['digits'][4]['hidden']:.1%}, "
                f"HUD {a['frames']['cydeck-strip']['margin']:.2f}pt, "
                f"mesh crossings {len(a['collisions'])}",
            )
        photos[key] = {}
        for image in sorted(p.glob("*.png")):
            photos[key][image.stem] = "data:image/png;base64," + base64.b64encode(
                image.read_bytes()
            ).decode("ascii")
        if len(photos[key]) != 40:
            raise RuntimeError("Expected 16 orthographic and 24 app/control frames")
        if key == "C":
            shutil.copyfile(p / "Alt.glb", dst / "candidate.glb")
        shutil.copyfile(root / (key + ".log"), dst / (key + ".log"))
    spreadsheet(report, dst)
    sheet([root / key / "cydeck-panel380.png" for key in models], dst / "hands.png")
    sheet(
        [
            root / models[-1] / ("cydeck-panel380" + suffix + ".png")
            for suffix in ("", "-no-halo", "-glyph")
        ],
        dst / "light.png",
    )
    payload = {"models": report, "tests": tests}
    (dst / "summary.json").write_text(dumps(payload))
    (dst / "geometry.json").write_text(dumps(graphics))
    template = (HERE / "viewer.html").read_text()
    content = template.replace(
        "__REVIEW_DATA__", dumps(dict(**payload, geometry=graphics, photos=photos))
    )
    (dst / "index.html").write_text(content)
    print(
        f"{len(tests)} paired controls passed. {len(models)} builds, {sum(map(len, photos.values()))} Metal images."
    )
    return sum(
        r["level"] == "error"
        for model in report.values()
        for s in "LR"
        for r in model[s]["findings"]
    )


if __name__ == "__main__":
    n = run(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
    if n and "--strict" in sys.argv:
        sys.exit(2)
