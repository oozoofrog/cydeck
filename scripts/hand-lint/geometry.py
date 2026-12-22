"""Stage units, +Y down, +Z toward the observer. No screen-order anatomy tests."""

import itertools

import numpy as np
from scipy.optimize import least_squares
from scipy.spatial import ConvexHull, cKDTree

norm = np.linalg.norm
PAIRS = list(itertools.combinations(range(1, 6), 2))


def unit(a):
    return a / np.maximum(norm(a, axis=-1, keepdims=True), 1e-10)


def lengths(j):
    return norm(np.diff(j, axis=-2), axis=-1)


def angle(u, v):
    return np.degrees(np.arccos(np.clip(unit(u) @ unit(v), -1, 1)))


def perspective(p, eye, focal):
    depth = eye[2] - p[..., 2]
    if np.min(depth) <= 0:
        raise ValueError("joint behind camera")
    return (p[..., :2] - eye[:2]) * (focal / depth)[..., None]


def optics(chain, eye, focal):
    delta = np.diff(chain, axis=0)
    # Orthographic shortening and depth-dependent magnification are independent.
    # Off-axis perspective also moves the ray radially. Keep that term separate.
    xy = perspective(chain, eye, focal)
    mag = focal / (eye[2] - chain[:, 2])
    return {
        "length": lengths(chain),
        "screen": lengths(xy),
        "shortening": norm(delta[:, :2], axis=1) / np.maximum(lengths(chain), 1e-8),
        "magnification": mag,
        "depth": chain[:, 2],
        "xy": xy,
    }


# Mohamed Ibrahim et al. Table 2. Columns MCP, PIP, DIP. Signed extension
# is negative. Mean + two SD describes a deliberately broad review envelope.
FLEX = np.array(
    [[86, 97.2, 81.6], [86.6, 96.2, 84.5], [84.2, 96, 82.1], [85, 91.8, 84.6]]
)
EXT = np.array(
    [[25.7, 13.7, 6], [24.7, 15.6, 8.4], [22.3, 16.2, 8.1], [26.3, 13.2, 6.8]]
)
FLEX_SD = np.array(
    [[9.2, 16.9, 13.9], [10.4, 15.8, 13.1], [8.6, 15.9, 14.6], [8.4, 12.7, 12.9]]
)
EXT_SD = np.array([[6.8, 7.8, 6], [6.7, 8.1, 6.7], [7.1, 8, 6.8], [6.2, 8.4, 6.7]])


def limits(digit):
    if digit == 0:  # Thumb MCP and IP only. CMC has its own saddle plane.
        return np.array([-15.0, -45.0]), np.array([70.0, 90.0])
    i = digit - 1
    return -(EXT[i] + 2 * EXT_SD[i]), FLEX[i] + 2 * FLEX_SD[i]


def kinematics(points, axes, rest, digit):
    """Find a bounded hinge chain, with abduction at MCP. Thumb CMC
    independently chooses the flexion plane. Fit all joints, not just tip.
    """
    forward, up, radial = axes
    cmc, root = points[:2]
    vectors = np.diff(points[1:], axis=0)
    ray = unit(root - cmc)
    if digit == 0:
        # The thumb flexes across the palm. Rotate the opposition plane
        # around its own metacarpal so the twist need not match digit 2.
        forward = ray
        across = -radial
        up = unit(across - forward * (forward @ across))
        radial = np.cross(forward, up)
    azimuth = np.arctan2(vectors[0] @ radial, vectors[0] @ forward)
    aim = np.cos(azimuth) * forward + np.sin(azimuth) * radial
    if digit == 0:
        azimuth = np.arctan2(vectors[0] @ radial, vectors[0] @ up)
        aim = forward
        up = np.cos(azimuth) * up + np.sin(azimuth) * radial
    bearing = np.unwrap(np.arctan2(vectors @ up, vectors @ aim))
    angles = np.degrees(np.diff(bearing, prepend=0))
    lo, hi = limits(digit)
    splay = np.degrees(azimuth)
    cap = 180 if not digit else 32
    lower, upper = np.r_[-cap, lo], np.r_[cap, hi]

    def residual(q):
        a = np.radians(q[0])
        e = np.radians(q[1:].cumsum())[:, None]
        f, u = (
            (forward, np.cos(a) * up + np.sin(a) * np.cross(forward, up))
            if not digit
            else (np.cos(a) * forward + np.sin(a) * radial, up)
        )
        bones = (np.cos(e) * f + np.sin(e) * u) * lengths(rest[1:])[:, None]
        return (root + bones.cumsum(0) - points[2:]).ravel()

    if digit == 0:
        # Use the unrotated thumb plane in the solver.
        up = unit(across - forward * (forward @ across))
    fit = least_squares(
        residual,
        np.clip(np.r_[splay, angles], lower, upper),
        bounds=(lower, upper),
        max_nfev=100,
    )
    return {
        "angles": angles,
        "splay": splay,
        "ik": fit.x,
        "rms": np.sqrt(np.mean(np.sum(fit.fun.reshape(-1, 3) ** 2, axis=1))),
        "cmc": [
            np.degrees(np.arcsin(np.clip(ray @ axes[1], -1, 1))),
            np.degrees(np.arctan2(ray @ axes[2], ray @ axes[0])),
        ],
    }


def section(vertices, faces, center, axis, selector):
    """Intersect the indexed surface with a plane. Follow shared edge IDs
    to isolate the nearest closed contour instead of measuring neighbours."""
    axis = unit(axis)
    u = unit(np.cross(axis, selector))
    if norm(u) < 0.1:
        u = unit(np.cross(axis, np.eye(3)[np.argmin(abs(axis))]))
    v = np.cross(u, axis)
    signed = (vertices - center) @ axis + 1e-7
    sides = (signed[faces] > 0).sum(1)
    cut = faces[(sides != 0) & (sides != 3)]
    points, graph = {}, {}
    for a, b, c in cut:
        pair = []
        for i, j in [(a, b), (b, c), (c, a)]:
            if (signed[i] > 0) == (signed[j] > 0):
                continue
            key = (min(i, j), max(i, j))
            if key not in points:
                k = signed[i] / (signed[i] - signed[j])
                points[key] = vertices[i] + k * (vertices[j] - vertices[i])
            pair.append(key)
        x, y = pair
        graph.setdefault(x, []).append(y)
        graph.setdefault(y, []).append(x)
    loops = []
    while graph:
        key = next(iter(graph))
        connected = []
        todo = [key]
        closed = True
        while todo:
            i = todo.pop()
            if i not in graph:
                continue
            neighbours = graph.pop(i)
            closed &= len(neighbours) == 2
            todo.extend(neighbours)
            connected.append(points[i])
        if closed and len(connected) > 3:
            loop = np.array(connected)
            xy = (loop - center) @ np.stack((u, v)).T
            hull = ConvexHull(xy)
            # Prefer the loop enclosing the measured joint.
            gap = np.maximum(0, hull.equations[:, -1].max())
            loops.append((gap * 8 + norm(xy.mean(0)), loop, xy, hull))
    if not loops:
        raise ValueError("no closed section through hand")
    _, contour, xy, hull = min(loops, key=lambda x: x[0])
    return contour, xy, hull.volume


def crossing_edges(edges, triangles):
    """Vectorised strict segment/triangle crossings. Exclude boundary contact."""
    p, q = edges.transpose(1, 0, 2)
    a, b, c = triangles.transpose(1, 0, 2)
    t = q - p
    h = np.cross(t, c - a)

    def dot(x, y):
        return np.einsum("ij,ij->i", x, y)

    det = dot(b - a, h)
    inv = np.divide(1.0, det, out=np.zeros_like(det), where=abs(det) > 1e-11)
    v = np.cross(p - a, b - a)
    s = dot(p - a, h) * inv
    u = dot(t, v) * inv
    r = dot(c - a, v) * inv
    eps = 1e-7
    return (s > eps) & (u > eps) & (s + u < 1 - eps) & (r > eps) & (r < 1 - eps)


def collisions(tris, owners):
    """AABB broad phase then mesh intersections, independent of camera."""
    groups = {i: tris[owners == i] for i in range(1, 6)}
    found = {}
    for i, j in PAIRS:
        a, b = groups[i], groups[j]
        if not len(a) or not len(b):
            continue
        x, y = a.mean(1), b.mean(1)
        radius = norm(a - x[:, None], axis=2).max() + norm(b - y[:, None], axis=2).max()
        near = cKDTree(x).sparse_distance_matrix(
            cKDTree(y), radius, output_type="coo_matrix"
        )
        p, q = a[near.row], b[near.col]
        test = ((p.min(1) <= q.max(1)) & (q.min(1) <= p.max(1))).all(1)
        p, q = p[test], q[test]
        if not len(p):
            continue
        clash = np.zeros(len(p), bool)
        for k in range(3):
            edge = [k, (k + 1) % 3]
            clash |= crossing_edges(p[:, edge], q) | crossing_edges(q[:, edge], p)
        if clash.any():
            found[f"{i}-{j}"] = {
                "count": int(clash.sum()),
                "point": (p[clash].mean((0, 1)) + q[clash].mean((0, 1))) / 2,
            }
    return found


def surfaces(projected, tri, labels, zoom=6):
    """Per-digit z buffers in the app camera. The host is orthographic
    after UpdateOffering.project, so interpolated depth is affine here."""
    xy = projected[:, :2] * zoom
    origin = np.floor(xy.min(axis=0))
    width, height = np.ceil(xy.max(axis=0) - origin).astype(int) + 1
    if max(width, height) > 4096:
        raise ValueError("projection overflow")
    layers = np.full((6, height, width), -np.inf)
    for ids, label in zip(tri, labels):
        a, b, c = xy[ids] - origin
        left, top = np.ceil(np.minimum(np.minimum(a, b), c)).astype(int)
        right, bottom = np.floor(np.maximum(np.maximum(a, b), c)).astype(int)
        if right < left or bottom < top:
            continue
        u, v = b - a, c - a
        det = u[0] * v[1] - u[1] * v[0]
        if abs(det) < 1e-9:
            continue
        y, x = np.ogrid[top : bottom + 1, left : right + 1]
        s = ((x - a[0]) * v[1] - (y - a[1]) * v[0]) / det
        t = (u[0] * (y - a[1]) - u[1] * (x - a[0])) / det
        inside = (s >= 0) & (t >= 0) & (s + t <= 1)
        z = projected[ids, 2]
        dst = layers[label, top : bottom + 1, left : right + 1]
        np.maximum(
            dst, z[0] + (z[1] - z[0]) * s + (z[2] - z[0]) * t, out=dst, where=inside
        )
    return layers, origin
