"""Recover the actual generator's skeletal landmarks. Refuse stale pairings."""

import hashlib
import json
import runpy
import sys
from pathlib import Path

import numpy as np


def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def skeleton(g, suffix, sign):
    base, spec = g["base"], g["s"]

    def joint(bone, end="head"):
        key = spec["bones"][bone + "." + suffix][end]
        return base[spec["joints"][key]].mean(axis=0) * [sign, 1, 1]

    w = joint("wrist")
    forward = joint("finger3-1") - w
    across = joint("finger2-1") - joint("finger5-1")
    basis = g["basis"](forward, np.cross(across, forward))

    def local(name, end="head"):
        return (joint(name, end) - w) @ basis * 0.795

    ref = []
    for i in range(1, 6):
        joints = [local(f"finger{i}-{k}") for k in (1, 2, 3)]
        joints.append(local(f"finger{i}-3", "tail"))
        if i > 1:
            joints.insert(0, local(f"metacarpal{i - 1}"))
        ref.append(joints)
    posed = [
        np.vstack((np.array(row[:-3]) * g.get("palm_scale", 1), target))
        for row, target in zip(ref, g["fingers"])
    ]
    local_points = np.vstack([*posed, [[0, 0, 0], [1, 0, 0], [0, -1, 0], [0, 0, 1]]])
    points = (g["wrist"] + local_points @ g["hand"].T) * [sign, 1, 1]

    # Preserve vertex identity across the indexed collar cut. Do not classify
    # crossing fingers by nearest centre in the final projection.
    weight = np.zeros((len(base), 5))
    for bone, links in g["weights"].items():
        if bone.endswith("." + suffix) and bone.startswith("finger"):
            i = int(bone[6]) - 1
            ids, values = np.array(links).T
            weight[ids.astype(int), i] += values
    w = weight[g["idx"]]
    labels = np.where(w.max(1) > 0.45, 1 + w.argmax(1), 0)
    return {
        "landmarks": points.tolist(),
        "reference": [np.array(a).tolist() for a in ref],
        "labels": labels.tolist(),
        "local": local_points.tolist(),
    }


def prepare(script, source, model, dest, use_generated=False):
    dest.mkdir(parents=True, exist_ok=True)
    regenerated = dest / "Alt.glb"
    old = sys.argv
    try:
        sys.argv = list(map(str, [script, source, regenerated]))
        g = runpy.run_path(str(script), run_name="__main__")
    finally:
        sys.argv = old
    if not use_generated:
        if model.parent.name == "alt-finger-review":
            expected = (
                "54d8130854b1cfc1ca11fe39a231fd866aff6aa3fc46f7fd79493ffa0b826901"
            )
            if model.exists() and digest(model) != expected:
                raise ValueError(
                    "The previous review changed. Update its patch and digest together."
                )
        else:
            expected = digest(model)
        if digest(regenerated) != expected:
            raise ValueError(
                f"{model}: metadata doesn't reproduce the GLB. Supply the matching generator."
            )
    hands = {
        side: skeleton(g, suffix, sign)
        for side, suffix, sign in [("L", "R", 1), ("R", "L", -1)]
    }
    (dest / "rig.json").write_text(json.dumps(hands))
    (dest / "input.json").write_text(
        json.dumps({k: h["landmarks"] for k, h in hands.items()})
    )
    (dest / "sha256").write_text(digest(regenerated))


if __name__ == "__main__":
    prepare(*map(Path, sys.argv[1:5]), use_generated="--new" in sys.argv)
