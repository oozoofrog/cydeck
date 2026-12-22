"""Measurements from captured Swift positions, in stage coordinates and app points."""

import itertools
import json
import subprocess

import numpy as np
from geometry import (
    PAIRS,
    angle,
    collisions,
    kinematics,
    lengths,
    norm,
    optics,
    perspective,
    section,
    surfaces,
    unit,
)

NAMES = ["엄지", "검지", "중지", "약지", "소지"]
BONES = ["기절", "중절", "말절"]
KEYS = ["cydeck"]
SIZES = ["panel380", "panel320", "strip", "xray"]
ZOOM = 8


def get(folder, name):
    return json.loads((folder / (name + ".json")).read_text())


def chains(a):
    return np.split(a[:24], [4, 9, 14, 19])


def section_data(verts, faces, chain, up, eye, focal):
    data = []
    for a, b in itertools.pairwise(chain[1:]):
        row = []
        for t in (0.25, 0.5, 0.75):
            center = a + (b - a) * t
            cut, plane, area = section(verts, faces, center, b - a, up)
            px = perspective(cut, eye, focal)
            direction = unit(
                np.diff(perspective(np.array([a, b]), eye, focal), axis=0)[0]
            )
            apparent = np.ptp(px @ [-direction[1], direction[0]])
            row.append([*np.ptp(plane, axis=0), area, apparent])
        data.append(row)
    return np.array(data)


def palm_metrics(p, tri, wrist, base, up, sign):
    axis = base - wrist
    slices = {}

    def sample(t, fractions):
        _, q, area = section(p, tri, wrist + t * axis, axis, up)
        u, v = q.T
        # Positive lateral axis runs toward the little finger.
        u = u * sign
        width = np.ptp(u)
        line = np.roll(np.stack((u, v), axis=1), -1, axis=0)

        def thickness(x):
            k = (u < x) != (line[:, 0] < x)
            s = (x - u[k]) / (line[k, 0] - u[k])
            return np.ptp(v[k] + s * (line[k, 1] - v[k]))

        return (
            width,
            np.array([thickness(u.min() + f * width) for f in fractions]),
            area,
        )

    for label, t in [("wrist", 0), ("palm", 0.52), ("arch", 0.78)]:
        width, h, area = sample(t, (0.23, 0.5, 0.77))
        slices[label] = [width, *h, area]
    # Estimate radial and ulnar palm pads separately by integrating the
    # outer thirds of the skin envelope. No claim about muscle volume.
    strips, depths = [], []
    ts = np.linspace(0.15, 0.75, 7)
    for t in ts:
        width, h, _ = sample(t, (np.arange(30) + 0.5) / 30)
        strips.append([sum(h[:10]) * width / 30, sum(h[-10:]) * width / 30])
        depths.append(float(np.mean(h[10:20])))
    return slices, np.trapezoid(strips, ts * norm(axis), axis=0), depths


def hand(folder, side):
    r = get(folder, "rig")[side]
    start = chains(np.array(r["landmarks"]))
    refs = [np.array(a) for a in r["reference"]]
    frame = np.array(get(folder, side + "-frame"))
    wrist, elbow, center, eye, cube = frame
    skin = np.array(get(folder, side + "-skin"))
    tri = np.array(get(folder, side + "-tri")).reshape(-1, 3)
    mats = np.array(get(folder, side + "-views"))
    meta = np.array(get(folder, side + "-joints"))
    posed = chains(meta[:, :3])
    base, world, proj = skin[:, 2:5], skin[:, 5:8], skin[:, 11:14]
    owner = np.array(r["labels"])[skin[:, 0].astype(int)]
    labels = np.array([np.bincount(row).argmax() for row in owner[tri]])
    if set(owner[skin[:, 1] > 0]) != {1, 2, 3, 4, 5}:
        raise ValueError("Missing digit weights or stale vertex indices")
    # Compare the projection of every hand vertex against the
    # declared focal length to catch drift and mistaken coordinate spaces.
    focal = 145.0
    error = np.max(abs(perspective(world, eye, focal) - proj[:, :2]))
    layers, _ = surfaces(proj, tri, labels, ZOOM)
    occupied = np.isfinite(layers)
    visible = layers.argmax(0)
    side_sign = 1 if side == "L" else -1
    # Reconstruct the rigid palm frame from MCP landmarks, independent of
    # the skin's blended bend across the wrist.
    x = mats[5, 0]
    up = mats[5, 2]
    radial = unit(np.cross(up, x)) * side_sign
    axes = np.array([x, up, radial])
    orig_up = unit(np.array(r["landmarks"])[26] - np.array(r["landmarks"])[24])
    digits = []
    for i, (joints, rest, ref) in enumerate(zip(posed, start, refs)):
        tagged = np.flatnonzero(skin[:, 1] == i + 1)
        if len(tagged) != 1 or owner[tagged[0]] != i + 1:
            raise ValueError("ambiguous tip")
        idx = tagged[0]
        d = optics(joints[1:], eye, focal)
        d.update(kinematics(joints, axes, rest, i))
        d.update(
            tip=proj[idx, :2],
            tipWorld=world[idx],
            wristOffset=world[idx] - wrist,
            palmOffset=world[idx] - center,
            cubeOffset=world[idx] - cube,
            mcp=joints[1],
            total=sum(d["length"]),
            mc=norm(joints[0] - joints[1]),
            referenceMC=lengths(ref)[0],
            ref=lengths(ref[1:]),
            rest=lengths(rest[1:]),
            shaft=unit(joints[2] - joints[1]),
            j=joints,
        )
        # Section at 1/4, 1/2, 3/4 of each bone. Reject the shared web
        # when its area dwarfs the distal two samples.
        a = section_data(base, tri, rest, orig_up, eye, focal)
        b = section_data(world, tri, joints, up, eye, focal)
        valid = (a[:, :, 2] <= 2.4 * a[:, 2:3, 2]) & (b[:, :, 2] <= 2.4 * b[:, 2:3, 2])
        d["samples"] = valid.sum(axis=1)
        # Use matching sample locations before and after deformation. The
        # report records which edge of the web could not be isolated.
        d["stations"] = valid
        for cuts in (a, b):
            for k in range(len(cuts)):
                cuts[k, ~valid[k]] = cuts[k, np.flatnonzero(valid[k])[0]]
        d["sections"] = b
        d["baseSections"] = a
        d["volumeRatio"] = (b[:, :, 2].mean(1, where=valid) * d["length"]) / (
            a[:, :, 2].mean(1, where=valid) * d["rest"]
        )
        d["areaRatio"] = np.nanmedian(
            np.where(valid, b[:, :, 2] / a[:, :, 2], np.nan), axis=1
        )
        d["widthRatio"] = b[:, 1, 0] / a[:, 1, 0]
        region = occupied[i + 1]
        d["hidden"] = 1 - (visible == i + 1).sum() / max(1, region.sum())
        d["silhouetteArea"] = (visible == i + 1).sum() / ZOOM**2
        d["occludedBy"] = [
            np.count_nonzero(region & (visible == j)) / max(1, region.sum())
            if j != i + 1
            else 0.0
            for j in range(6)
        ]
        digits.append(d)
    for i, d in enumerate(digits):
        d["adjacentOffsets"] = {
            str(k): d["tipWorld"] - digits[k]["tipWorld"]
            for k in range(5)
            if abs(i - k) == 1
        }
    shared = {}
    for a, b in PAIRS:
        overlap = occupied[a] & occupied[b]
        shared[f"{a}-{b}"] = [
            overlap.sum() / ZOOM**2,
            (overlap & (layers[a] > layers[b])).sum() / ZOOM**2,
        ]
    arch = np.array([d["mcp"] for d in digits[1:]])
    chord = unit(arch[-1] - arch[0])
    ridge = (arch - arch[0]) @ unit(x - chord * (chord @ x))
    thumb = posed[0]
    palm, pads, profile = palm_metrics(world, tri, wrist, arch[1], up, side_sign)
    palm0, pads0, _ = palm_metrics(
        base, tri, np.array(r["landmarks"])[24], start[2][1], orig_up, side_sign
    )
    stats = {
        "digits": digits,
        "collisions": collisions(world[tri], labels),
        "overlap": shared,
        "wristAngle": angle(wrist - elbow, x),
        "arch": ridge,
        "opposition": norm(thumb[-1] - posed[4][1]),
        "web": angle(thumb[1] - thumb[0], posed[1][1] - posed[1][0]),
        "palm": palm,
        "palm0": palm0,
        "pads": pads,
        "padRatio": pads / pads0,
        "profile": profile,
        "tilt": unit(arch[1] - wrist),
        "cameraError": error,
        "mcOffsets": (arch - wrist) @ axes.T,
        "facing": up,
        "facingEye": up @ unit(eye - center),
        "splay": [angle(a["shaft"], b["shaft"]) for a, b in itertools.pairwise(digits)],
    }
    mesh = {
        "xyz": world,
        "indices": tri,
        "groups": labels,
        "projected": proj,
        "axes": mats,
        "frame": frame,
        "normals": skin[:, 8:11],
        "joints": meta[:24, :3],
        "projectedJoints": meta[:24, 3:5],
    }
    return stats, mesh


def frames(folder, key):
    x, y, scale, px, w, h, back = get(folder, key)

    def channel(suffix):
        cmd = [
            "ffmpeg",
            "-v",
            "error",
            "-i",
            str(folder / (key + suffix + ".png")),
            "-pix_fmt",
            "rgba",
            "-f",
            "rawvideo",
            "-",
        ]
        rgba = np.frombuffer(subprocess.check_output(cmd), np.uint8).reshape(
            int(h), int(w), 4
        )
        return rgba[:, :, :3].max(axis=2).astype(float) * (rgba[:, :, 3] / 255)

    return {
        "size": [w, h],
        "focus": np.array([x, y]),
        "scale": scale,
        "px": px,
        "rear": back,
    }, [channel(suffix) for suffix in ("", "-no-halo", "-glyph")]


def roll_study(mesh, side):
    """Rigid sensitivity test only. No new wrist skinning or lighting."""
    from scipy.spatial.transform import Rotation

    wrist, _, center, eye, _ = mesh["frame"]
    forward, _, facing = mesh["axes"][5]
    samples = []
    for deg in (0, -15, -30, -45, -60, -75, -90, -105, -120):
        rot = Rotation.from_rotvec(np.radians(deg if side == "L" else -deg) * forward)
        moved = wrist + rot.apply(mesh["xyz"] - wrist)
        projected = np.c_[perspective(moved, eye, 145.0), moved[:, 2]]
        layers, _ = surfaces(projected, mesh["indices"], mesh["groups"], ZOOM)
        visible = layers.argmax(0)
        hidden = [
            1 - (visible == i).sum() / max(1, np.isfinite(layers[i]).sum())
            for i in (4, 5)
        ]
        normal = rot.apply(facing)
        row = [deg, normal @ unit(eye - center), -normal[1], *hidden]
        samples.append(row)
    return samples


def bridge(samples, threshold=80):
    """How often are two bright ends joined over the full span?"""
    lit = samples > threshold
    valid = lit[0, :, :4].any(axis=1) & lit[0, :, -4:].any(axis=1)
    # Paired comparison over the same crosscuts. Ignore undecidable pairs.
    if valid.sum() < 3:
        return [None] * len(samples)
    return lit[:, valid, 4:-4].all(axis=2).mean(axis=1).tolist()


def outer_glow(mesh, coords, images, px):
    """Halo contribution 1–3pt beyond the little finger, away from digit 4.
    Use only exposed silhouette samples. The HUD can clip this band.
    """
    from scipy.ndimage import map_coordinates

    layers, origin = surfaces(
        np.column_stack((coords, mesh["xyz"][:, 2])),
        mesh["indices"],
        mesh["groups"],
        zoom=1,
    )
    front = layers.argmax(0)
    y, x = np.where(front == 5)
    if not len(y):
        return None, 0
    ring = np.argwhere(front == 4)
    if not len(ring):
        return None, 0
    outward = unit(np.array([y.mean(), x.mean()]) - ring.mean(axis=0))
    sy, sx = np.where(np.any(np.isfinite(layers), axis=0))
    boundary = np.c_[sy, sx]
    axis = np.array([-outward[1], outward[0]])
    across = np.rint(boundary @ axis)
    depth = boundary @ outward
    edges = []
    for col in np.unique(across):
        point = boundary[np.argmax(np.where(across == col, depth, -np.inf))]
        if front[tuple(point)] == 5:
            edges.append(point + origin[::-1])
    if not edges:
        return None, 0
    rays = (
        np.array(edges)[:, None, :] + np.linspace(1, 3, 5)[None, :, None] * px * outward
    )
    valid = ((rays >= 0) & (rays <= np.array(images[0].shape) - 1)).all(axis=(1, 2))
    if valid.sum() < 3:
        return None, int(valid.sum())
    delta = np.maximum(0, images[0] - images[1])
    intensity = map_coordinates(delta, rays[valid].transpose(2, 0, 1), order=1)
    return intensity.mean() / 255, int(valid.sum())


def frame_stats(stats, mesh, config, images):
    from scipy.ndimage import map_coordinates

    scale, focus, px = config["scale"], config["focus"], config["px"]

    def screen(q):
        return (q * scale + focus) * px

    coords = screen(mesh["projected"][:, :2])
    heights = coords[:, 1]
    distal = mesh["indices"][mesh["groups"] > 0].ravel()
    low = distal[np.argmax(heights[distal])]
    ds = stats["digits"]
    gaps = []
    for a, b in itertools.pairwise(ds):

        def along(xy):
            u = np.linspace(0.52, 0.97, 16)
            return np.stack(
                [np.interp(u, np.linspace(0, 1, len(xy)), z) for z in xy.T], -1
            )

        p, q = screen(along(a["xy"])), screen(along(b["xy"]))
        path = (
            p[:, None, :] + (q - p)[:, None, :] * np.linspace(0, 1, 19)[None, :, None]
        )
        at = path.transpose(2, 0, 1)[::-1]
        gaps.append(
            bridge(np.stack([map_coordinates(img, at, order=1) for img in images]))
        )
    nearest = np.max(mesh["xyz"][:, 2])
    tips = np.array([d["tip"] for d in ds])
    glow, count = outer_glow(mesh, coords, images, px)
    return {
        "outsideGlow": glow,
        "outsideSamples": count,
        "margin": (config["size"][1] - heights[low]) / px,
        "lowest": mesh["xyz"][low],
        "clearance": config["rear"] - nearest,
        "tips": screen(tips) / px,
        "bridge": gaps,
        "reach": (abs(tips[2, 0]) - abs(tips[:, 0])) * scale,
    }
