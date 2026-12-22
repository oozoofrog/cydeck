"""Fault injection using actual cropped triangles and controlled geometric fixtures."""

from copy import deepcopy

import numpy as np
from geometry import collisions, kinematics, lengths, optics, perspective, section
from measure import bridge
from rules import assess
from scipy.ndimage import gaussian_filter
from scipy.spatial.transform import Rotation


def controls(original, mesh):
    tests = []

    def report(name, positive, negative, detail):
        if not positive or negative:
            raise AssertionError(
                f"{name}: positive={positive}, false positive={negative}, {detail}"
            )
        tests.append([name, detail])

    # Keep unrelated findings out of each oracle.
    def hit(d, code, idx, frames=None):
        return any(
            r["code"] == code and r["digit"] == idx for r in assess(d, frames or {})
        )

    def alter(i, j, scale):
        d = deepcopy(original)
        finger = d["digits"][i]
        p = finger["j"][1:].copy()
        p[j + 1 :] += (scale - 1) * (p[j + 1] - p[j])
        finger["length"] = lengths(p)
        finger["total"] = sum(lengths(p))
        return d

    base = deepcopy(original)
    digit = base["digits"][4]
    digit["ref"] = digit["length"].copy()
    stretched = alter(4, 1, 1.4)
    stretched["digits"][4]["ref"] = digit["ref"]
    report(
        "소지 중절 40% 연장",
        hit(stretched, "link", 4),
        hit(base, "link", 4),
        "같은 관절의 기준 길이에서 1.40배",
    )
    normal = deepcopy(original)
    a, b = normal["digits"][2:4]
    a["length"] = np.array([3.5, 2.0, 1.5])
    b["length"] = a["length"] * 0.91
    for d in (a, b):
        d["total"] = sum(d["length"])
    swapped = deepcopy(normal)
    a, b = swapped["digits"][2:4]
    a["length"], b["length"] = b["length"], a["length"]
    for d in (a, b):
        d["total"] = sum(d["length"])
    report(
        "중지·약지 길이 역전",
        hit(swapped, "ordering", 3),
        hit(normal, "ordering", 3),
        "화면 순서와 독립적으로 3D 합 비교",
    )

    def bend(theta):
        hand = deepcopy(original)
        # Conventional palm frame. Reverse only the last hinge.
        p = np.array([[-3.0, 0, 0], [0, 0, 0], [3, 0, 0], [5, 0, 0], [6.5, 0, 0]])
        p[-1] = p[-2] + Rotation.from_euler("z", theta, degrees=True).apply(
            p[-1] - p[-2]
        )
        hand["digits"][3].update(kinematics(p, np.eye(3), p, 3))
        return hit(hand, "bend", 3)

    report("약지 DIP 역굴곡", bend(-50), bend(18), "−50° 검출, +18° 통과")

    # Closed cross section through a rotated elliptic tube. Reflect the
    # measured change into the same section rule as the captured model.
    t = np.arange(24) * np.pi / 12
    ring = np.stack([t * 0, np.cos(t), np.sin(t) * 0.82], 1)
    v = np.vstack([ring - [1, 0, 0], ring + [1, 0, 0]])
    f = np.array(
        [[i, (i + 1) % 24, i + 24] for i in range(24)]
        + [[i + 24, (i + 1) % 24, (i + 1) % 24 + 24] for i in range(24)]
    )

    def collapse(r):
        d = deepcopy(original)
        rot = Rotation.from_euler("z", 37, degrees=True)

        def area(radius):
            return section(
                rot.apply(v * [1, radius, radius]),
                f,
                np.zeros(3),
                rot.apply([1.0, 0, 0]),
                rot.apply([0.0, 1, 0]),
            )[2]

        d["digits"][3]["areaRatio"] = np.array([1.0, 1.0, area(r) / area(1)])
        return hit(d, "section", 3)

    report(
        "회전 중 두께 손실",
        collapse(0.65),
        collapse(1),
        "37° 회전, 반지름 35% 손실과 강체 회전 대조",
    )

    tris = mesh["xyz"][mesh["indices"]]
    own = mesh["groups"]

    def contact(delta):
        # Use entire distal patches separated in depth, then force penetration.
        a, b = [tris[own == i].copy() for i in [4, 5]]
        b += a.mean((0, 1)) - b.mean((0, 1)) + [0.1, 0.15, delta]
        return bool(
            collisions(np.concatenate([a, b]), np.repeat([4, 5], [len(a), len(b)]))
        )

    report(
        "약지·소지 메시 관통", contact(0.2), contact(10), "투영 중첩과 삼각형 교차 구별"
    )

    eye = np.array([0.0, 0.0, 170.0])
    fingers = np.array(
        [[0.0, 0.0, 60.0], [2.0, 0.0, 60.0], [4.0, 0.0, 60.0], [6.0, 0.0, 60.0]]
    )

    def turn(a):
        d = deepcopy(original)
        p = (
            Rotation.from_euler("y", a, degrees=True).apply(fingers - fingers[0])
            + fingers[0]
        )
        test = d["digits"][2]
        test.update(optics(p, eye, 145.0))
        test["rest"] = test["ref"] = lengths(fingers)
        return d

    toward = turn(-78)
    report(
        "카메라 방향의 정상 단축",
        hit(toward, "shortening", 2),
        hit(toward, "link", 2)
        or hit(toward, "stretch", 2)
        or hit(turn(0), "shortening", 2),
        "78° 회전 후 길이 오류 0건",
    )
    a, b = [optics(fingers + [0, 0, z], eye, 145.0) for z in [0, 55]]
    report(
        "같은 길이와 다른 깊이",
        np.allclose(a["length"], b["length"])
        and np.allclose(b["screen"], a["screen"] * 2),
        not np.allclose(b["shortening"], a["shortening"]),
        "거리 110 → 55, 화면 길이 2배, 3D 길이 유지",
    )
    strips = np.zeros((16, 19))
    strips[:, :8] = strips[:, -8:] = 230
    glare = gaussian_filter(strips, 2.5)

    def optical(lit):
        f = {
            "margin": 2,
            "clearance": 1,
            "bridge": [bridge(np.stack([lit, strips, strips]))],
        }
        return hit(original, "glow", 1, {"test": f})

    report(
        "외곽광이 틈을 메움",
        optical(glare),
        optical(strips),
        "3픽셀 틈을 둔 두 띠, 블러 유무 대조",
    )
    wrong = deepcopy(original)
    wrong["cameraError"] = np.max(
        abs(perspective(fingers, eye, 145.0) - perspective(fingers, eye, 125.0))
    )
    report(
        "초점거리 불일치",
        hit(wrong, "camera", 2),
        hit(dict(original, cameraError=0), "camera", 2),
        "145 → 125 재투영 편차 검출",
    )
    return tests
