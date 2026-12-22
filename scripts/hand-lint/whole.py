"""Compare the entire production figure with longitudinal hand variants."""

import base64
import json
import shutil
import sys
from pathlib import Path

import numpy as np
from measure import frame_stats, frames, get, hand
from report import dumps
from rules import assess
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components

HERE = Path(__file__).parent


def encode(buf):
    return base64.b64encode(buf).decode("ascii")


def geometry(path):
    raw = path.read_bytes()
    size = int.from_bytes(raw[12:16], "little")
    glb = json.loads(raw[20 : 20 + size])
    if (
        len(glb["nodes"]) != 1
        or len(glb["meshes"]) != 1
        or len(glb["meshes"][0]["primitives"]) != 1
    ):
        raise ValueError("Expected a single indexed figure")

    def values(index, dtype, dim):
        view = glb["bufferViews"][index]
        start = 28 + size + view["byteOffset"]
        return np.frombuffer(raw[start : start + view["byteLength"]], dtype).reshape(
            -1, dim
        )

    original = values(0, "<f4", 3) * np.array([100, -100, 100], dtype="f") + np.array(
        [0, 186.3, 0], dtype="f"
    )
    marks = values(3, "u1", 4)
    triangles = values(4, "<u4", 3)
    return original, marks, triangles


def continuity(mark, faces, xyz):
    # Verify connectedness from all fingertips through the wrists to the feet.
    edges = np.vstack([faces[:, [0, 1]], faces[:, [1, 2]], faces[:, [2, 0]]])
    graph = coo_matrix(
        (np.ones(len(edges)), (edges[:, 0], edges[:, 1])), shape=(len(xyz),) * 2
    )
    count, comp = connected_components(graph, directed=False)
    onBody = comp == comp[np.argmax(xyz[:, 1])]
    tags = mark[:, 2]
    region = mark[:, 0]
    if not onBody[region == 4].all() or not np.array_equal(
        np.sort(tags[onBody & (tags > 0)]), np.repeat(np.arange(1, 6), 2)
    ):
        raise ValueError("Disconnected wrist or missing digit")
    joins = edges[(region[edges[:, 0]] == 4) & (region[edges[:, 1]] != 4)]
    return {
        "islands": count,
        "bodyVertices": int(onBody.sum()),
        "tips": int((tags > 0).sum()),
        "bridges": len(joins),
        "height": np.ptp(xyz[:, 1]),
        "maskToFoot": xyz[:, 1].max() - xyz[region == 2, 1].min(),
    }


def run(root, dest, keys):
    dest.mkdir(exist_ok=True, parents=True)
    models, meta = {}, {}
    first = None
    for key in keys:
        p = root / key
        orig, marks, tri = geometry(p / "Alt.glb")
        posed = np.fromfile(p / "world.f32", "<f4").reshape(orig.shape)
        if not np.isfinite(posed).all():
            raise ValueError("Non-finite pose")
        audit = continuity(marks, tri, orig)
        points = np.column_stack([orig, posed])
        if first is None:
            first = points
            faces = tri
            groups = marks[:, 0].copy()
            info = {
                "source": encode(first),
                "index": encode(faces),
                "parts": encode(groups),
            }
        if not np.array_equal(faces, tri) or not np.array_equal(groups, marks[:, 0]):
            raise ValueError("Mismatched topology")
        # Same vertex identities and full index buffer in every view.
        changed = np.flatnonzero((first != points).any(axis=1)).astype("<u4")
        item = meta[key] = {
            "audit": audit,
            "sha": (p / "sha256").read_text(),
            "changed": len(changed),
        }
        display = models[key] = {
            "rows": encode(changed),
            "coordinates": encode(points[changed]),
            "frames": {},
        }
        meshes = {}
        for side in "LR":
            item[side], m = hand(p, side)
            meshes[side] = m
            if not np.allclose(
                posed[np.array(get(p, side + "-skin"))[:, 0].astype(int)],
                m["xyz"],
                rtol=0,
                atol=1e-5,
            ):
                raise ValueError("Full-pose and hand coordinates differ")
            display[side] = {
                "axes": m["axes"][5],
                "frame": m["frame"],
                "tips": [d["tipWorld"] for d in item[side]["digits"]],
            }
            item[side]["frames"] = {}
        for name in (
            "cydeck-panel380",
            "cydeck-panel320",
            "cydeck-xray",
            "cydeck-strip",
        ):
            config, images = frames(p, name)
            if not np.array_equal(get(p, name), get(root / keys[0], name)):
                raise ValueError(f"Camera mismatch in {name}")
            display["frames"][name] = encode((p / (name + ".png")).read_bytes())
            for side in "LR":
                a = item[side]
                # Share geometry from the pose captured in the same process.
                a["frames"][name] = frame_stats(a, meshes[side], config, images)
        for side in "LR":
            h = item[side]
            h["findings"] = assess(h, h["frames"])
            middle = h["digits"][2]
            h["handLength"] = (
                np.linalg.norm(middle["mcp"] - display[side]["frame"][0])
                + middle["total"]
            )
            h["chord"] = np.linalg.norm(middle["wristOffset"])
        shutil.copyfile(root / (key + ".log"), dest / (key + ".log"))
        print(
            key,
            audit["tips"],
            round(item["L"]["handLength"], 2),
            round(item["R"]["frames"]["cydeck-strip"]["margin"], 2),
        )
    (dest / "measurements.json").write_text(dumps(meta))
    page = (
        (HERE / "whole.html")
        .read_text()
        .replace("/*DRAW*/", (HERE / "figure.js").read_text())
    )
    page = page.replace(
        "__REVIEW__", dumps({"meta": meta, "common": info, "models": models})
    )
    (dest / "index.html").write_text(page)
    return sum(
        r["level"] == "error"
        for v in meta.values()
        for side in "LR"
        for r in v[side]["findings"]
    )


if __name__ == "__main__":
    n = run(Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3])
    if n and "--strict" in sys.argv:
        sys.exit(2)
