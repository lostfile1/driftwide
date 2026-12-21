#!/usr/bin/env python3
"""Builds IX (from the character model sheet) as a rigged, animated glTF
binary for Driftwide: messy black hair, I and X eyes, wavy mouth, black
leather moto jacket over a dark gray tee, loose blue jeans, black and white
sneakers.

    python3 make_ix.py [out.glb] [--detail N] [--tex N]

--detail scales the tessellation (1 = normal, about 6k triangles).
The model faces +Z (glTF's forward), feet at y = 0, about 1.85 m tall.
"""
import io
import json
import math
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw

# ------------------------------------------------------------------ settings
DETAIL = 1.0
TEX = 128
OUT = "IX.glb"
args = sys.argv[1:]
i = 0
while i < len(args):
    if args[i] == "--detail":
        DETAIL = float(args[i + 1]); i += 2
    elif args[i] == "--tex":
        TEX = int(args[i + 1]); i += 2
    else:
        OUT = args[i]; i += 1


def seg(n):
    return max(3, int(round(n * DETAIL)))


def hexcol(h):
    return tuple(int(h[k:k + 2], 16) / 255 for k in (1, 3, 5))


# palette from the sheet
COL = {
    "skin": "#F1D5B3", "hair": "#121212", "jacket": "#2B2B2B", "shirt": "#3A3A3A",
    "jeans": "#597CA8", "sneaker": "#1E1E1E", "white": "#F5F5F5", "sole": "#E6E6E6",
    "zip": "#C8C8C8", "trim": "#383838", "pocket": "#141414", "denim_dark": "#4A6A94",
}

# ------------------------------------------------------------------ skeleton
# name, parent, rest position (model space). No rest rotations, so each
# inverse bind matrix is just a translation.
BONES = [
    ("root", None, (0, 0, 0)),
    ("hips", "root", (0, 0.80, 0)),
    ("spine", "hips", (0, 0.96, 0)),
    ("chest", "spine", (0, 1.12, 0)),
    ("neck", "chest", (0, 1.30, 0)),
    ("head", "neck", (0, 1.36, 0)),
]
for side, sx in (("L", 1), ("R", -1)):
    BONES += [
        ("upperarm_" + side, "chest", (0.205 * sx, 1.25, 0)),
        ("forearm_" + side, "upperarm_" + side, (0.255 * sx, 1.00, -0.01)),
        ("hand_" + side, "forearm_" + side, (0.285 * sx, 0.79, 0.0)),
        ("thigh_" + side, "hips", (0.105 * sx, 0.78, 0)),
        ("shin_" + side, "thigh_" + side, (0.11 * sx, 0.44, 0)),
        ("foot_" + side, "shin_" + side, (0.11 * sx, 0.09, 0)),
    ]
BI = {b[0]: k for k, b in enumerate(BONES)}
BPOS = {b[0]: np.array(b[2], float) for b in BONES}

# ------------------------------------------------------------------ geometry
class Prim:
    def __init__(self):
        self.pos, self.nrm, self.uv, self.jnt, self.wgt, self.idx = [], [], [], [], [], []

    def count(self):
        return sum(len(p) for p in self.pos)


prims = {}


def add(mat, pos, tris, wfn, uv=None, normals=None):
    """Adds one piece: pos (n,3), tris (m,3); wfn(p) -> [(bone, w), ...]."""
    pos = np.asarray(pos, float)
    tris = np.asarray(tris, int)
    p = prims.setdefault(mat, Prim())
    base = p.count()
    if normals is None:
        normals = np.zeros_like(pos)
        a, b, c = pos[tris[:, 0]], pos[tris[:, 1]], pos[tris[:, 2]]
        fn = np.cross(b - a, c - a)
        for k in range(3):
            np.add.at(normals, tris[:, k], fn)
    ln = np.linalg.norm(normals, axis=1, keepdims=True)
    normals = normals / np.where(ln < 1e-9, 1, ln)
    j = np.zeros((len(pos), 4), np.uint8)
    w = np.zeros((len(pos), 4), np.float32)
    for v, q in enumerate(pos):
        inf = sorted(wfn(q), key=lambda t: -t[1])[:4]
        tot = sum(x[1] for x in inf) or 1
        for s, (bn, ww) in enumerate(inf):
            j[v, s] = BI[bn]
            w[v, s] = ww / tot
    p.pos.append(pos)
    p.nrm.append(normals)
    p.uv.append(np.zeros((len(pos), 2)) if uv is None else np.asarray(uv, float))
    p.jnt.append(j)
    p.wgt.append(w)
    p.idx.append(tris + base)


def rigid(b):
    return lambda p: [(b, 1.0)]


def smooth01(x):
    x = min(1.0, max(0.0, x))
    return x * x * (3 - 2 * x)


def chain(a, b, joint, axis, blend):
    """Weights blending bone a into bone b around `joint`, along `axis`."""
    joint = np.array(joint, float)
    axis = np.array(axis, float) / np.linalg.norm(axis)

    def f(p):
        t = np.dot(p - joint, axis) / blend
        wb = smooth01(0.5 + 0.5 * t)
        return [(a, 1 - wb), (b, wb)]
    return f


def by_y(levels):
    """Blend between bones by height: levels = [(y, bone), ...] ascending."""
    def f(p):
        y = p[1]
        if y <= levels[0][0]:
            return [(levels[0][1], 1)]
        for (y0, b0), (y1, b1) in zip(levels, levels[1:]):
            if y <= y1:
                t = smooth01((y - y0) / (y1 - y0))
                return [(b0, 1 - t), (b1, t)]
        return [(levels[-1][1], 1)]
    return f


def ellipsoid(center, radii, nu, nv, keep=None):
    cx, cy, cz = center
    rx, ry, rz = radii
    pts, nrm = [], []
    for j in range(nv + 1):
        th = math.pi * j / nv
        for i in range(nu):
            ph = 2 * math.pi * i / nu
            d = np.array([math.sin(th) * math.sin(ph), math.cos(th), math.sin(th) * math.cos(ph)])
            pts.append([cx + rx * d[0], cy + ry * d[1], cz + rz * d[2]])
            nrm.append(d / np.array(radii))
    tris = []
    for j in range(nv):
        for i in range(nu):
            a = j * nu + i
            b = j * nu + (i + 1) % nu
            c = (j + 1) * nu + i
            d = (j + 1) * nu + (i + 1) % nu
            for t in ((a, c, b), (b, c, d)):
                if keep is None or keep(np.mean([pts[k] for k in t], axis=0)):
                    tris.append(t)
    return np.array(pts), np.array(tris), np.array(nrm)


def tube(rings, n, closed_ends=True, gap=None):
    """rings: [(center, rx, rz), ...] along a path (mostly vertical).
    Ring axes: x and z in the plane perpendicular to the path.
    gap: (angle_lo, angle_hi) around +Z to leave open (radians)."""
    pts = []
    centers = [np.array(r[0], float) for r in rings]
    for k, (c, rx, rz) in enumerate(rings):
        c = centers[k]
        d = centers[min(k + 1, len(rings) - 1)] - centers[max(k - 1, 0)]
        d = d / np.linalg.norm(d)
        ref = np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([1.0, 0, 0])
        u = np.cross(ref, d); u /= np.linalg.norm(u)   # sideways (x-ish)
        if u[0] < 0 and abs(d[1]) > 0.5:
            u = -u
        v = np.cross(u, d) if d[1] > 0 else np.cross(d, u)   # forward (+z-ish)
        for i in range(n):
            a = 2 * math.pi * i / n
            pts.append(c + u * rx * math.sin(a) + v * rz * math.cos(a))
    tris = []
    for k in range(len(rings) - 1):
        for i in range(n):
            a = 2 * math.pi * (i + 0.5) / n
            if gap and (a < gap[1] or a > 2 * math.pi - gap[1]):
                continue
            p0, p1 = k * n + i, k * n + (i + 1) % n
            q0, q1 = (k + 1) * n + i, (k + 1) * n + (i + 1) % n
            tris += [(p0, p1, q0), (p1, q1, q0)]
    pts = list(pts)
    if closed_ends and not gap:
        for k, flip in ((0, True), (len(rings) - 1, False)):
            ci = len(pts)
            pts.append(centers[k])
            for i in range(n):
                a, b = k * n + i, k * n + (i + 1) % n
                tris.append((ci, b, a) if flip else (ci, a, b))
    # make triangles face outward (rings may go up or down)
    P = np.array(pts)
    T = np.array(tris)
    mid = np.mean(P, axis=0)
    out = []
    for t in T:
        a, b, c = P[t]
        n_ = np.cross(b - a, c - a)
        # outward = away from the local path centre
        k = min(range(len(centers)), key=lambda kk: np.linalg.norm(centers[kk] - (a + b + c) / 3))
        if np.dot(n_, (a + b + c) / 3 - centers[k]) < 0:
            t = t[[0, 2, 1]]
        out.append(t)
    return P, np.array(out)


def box(lo, hi):
    lo, hi = np.array(lo, float), np.array(hi, float)
    pts, tris = [], []
    faces = [((0, 1, 2), 0, -1), ((0, 1, 2), 0, 1), ((1, 0, 2), 1, -1), ((1, 0, 2), 1, 1), ((2, 0, 1), 2, -1), ((2, 0, 1), 2, 1)]
    for (ax, a1, a2), axis, sgn in [((f[0][0], f[0][1], f[0][2]), f[1], f[2]) for f in faces]:
        o = [i for i in range(3) if i != axis]
        base = len(pts)
        for s, t in ((0, 0), (1, 0), (1, 1), (0, 1)):
            p = np.zeros(3)
            p[axis] = hi[axis] if sgn > 0 else lo[axis]
            p[o[0]] = hi[o[0]] if s else lo[o[0]]
            p[o[1]] = hi[o[1]] if t else lo[o[1]]
            pts.append(p)
        quad = [(base, base + 1, base + 2), (base, base + 2, base + 3)]
        for q in quad:
            a, b, c = (pts[k] for k in q)
            n_ = np.cross(b - a, c - a)
            want = np.zeros(3); want[axis] = sgn
            tris.append(q if np.dot(n_, want) > 0 else (q[0], q[2], q[1]))
    return np.array(pts), np.array(tris)


def cone(base, tip, r, n):
    base, tip = np.array(base, float), np.array(tip, float)
    d = tip - base; d /= np.linalg.norm(d)
    ref = np.array([0, 1.0, 0]) if abs(d[1]) < 0.9 else np.array([1.0, 0, 0])
    u = np.cross(ref, d); u /= np.linalg.norm(u)
    v = np.cross(d, u)
    pts = [base + (u * math.cos(2 * math.pi * i / n) + v * math.sin(2 * math.pi * i / n)) * r for i in range(n)]
    pts.append(tip)
    tris = []
    for i in range(n):
        a, b = i, (i + 1) % n
        tris.append((a, b, n))
    pts.append(base)
    for i in range(n):
        tris.append((n + 1, (i + 1) % n, i))
    P, T = np.array(pts), np.array(tris)
    fixed = []
    for t in T:
        a, b, c = P[t]
        nn = np.cross(b - a, c - a)
        if np.dot(nn, (a + b + c) / 3 - (base + tip) / 2) < 0:
            t = t[[0, 2, 1]]
        fixed.append(t)
    return P, np.array(fixed)


# ---- head and face
HEAD_C = np.array([0, 1.63, 0.0])
HEAD_R = np.array([0.30, 0.305, 0.265])
FACE_SPAN = 0.24   # half-width of the face texture on the head (m)


def face_uv(p):
    rel = p - HEAD_C
    if rel[2] < 0.02:   # back of the head: plain skin
        return (0.02 if rel[0] < 0 else 0.98, 0.5)
    # character's left (+X) is on the viewer's right
    u = 0.5 + rel[0] / (2 * FACE_SPAN)
    v = 0.5 - rel[1] / (2 * FACE_SPAN)
    return (min(0.99, max(0.01, u)), min(0.99, max(0.01, v)))


P, T, N = ellipsoid(HEAD_C, HEAD_R, seg(24), seg(16))
add("face", P, T, rigid("head"), uv=[face_uv(p) for p in P], normals=N)
# ears (little bumps, mostly hidden by hair)
for sx in (1, -1):
    P, T, N = ellipsoid(HEAD_C + [0.29 * sx, -0.03, 0], (0.035, 0.05, 0.04), seg(8), seg(5))
    add("skin", P, T, rigid("head"), normals=N)
# neck
P, T = tube([((0, 1.27, 0), 0.07, 0.065), ((0, 1.40, 0), 0.07, 0.065)], seg(10))
add("skin", P, T, by_y([(1.30, "neck"), (1.38, "head")]))

# ---- hair: a cap over the top, back and sides, plus shaggy spikes
def keep_hair(c):
    rel = c - HEAD_C
    # leave the face open: front, below the fringe line
    if rel[2] > 0.0 and rel[1] < 0.15 and abs(rel[0]) < 0.235:
        return False
    return rel[1] > -0.24 or rel[2] < -0.05


P, T, N = ellipsoid(HEAD_C + [0, 0.03, -0.015], HEAD_R * [1.13, 1.1, 1.15], seg(24), seg(14), keep=keep_hair)
add("hair", P, T, rigid("head"), normals=N)

rng = np.random.default_rng(9)
spikes = []
# A shaggy mop like the sheet: a round mass of fat locks that fall down and
# out, shorter tufts on the crown, side locks framing the face to about chin
# level, and a fringe that stops above the eyes.
n_locks = int(70 * DETAIL)
golden = math.pi * (3 - math.sqrt(5))
for k in range(n_locks):
    # spread evenly over the head (Fibonacci sphere), skipping the face
    yv = 1 - 2 * (k + 0.5) / n_locks
    th = math.acos(yv)
    ph = (k * golden) % (2 * math.pi) - math.pi
    if th > 2.15:
        continue                                  # under the chin
    if abs(ph) < 0.95 and th > 0.75:
        continue                                  # the face
    d = np.array([math.sin(th) * math.sin(ph), math.cos(th), math.sin(th) * math.cos(ph)])
    base = HEAD_C + d * HEAD_R * 1.0
    # crown tufts point out (a little up); lower locks hang down and out
    hang = smooth01((th - 0.5) / 1.1)
    out = d * (1.0 - 0.15 * hang) + np.array([0, -1.0, 0]) * hang * 0.65 + rng.normal(0, 0.12, 3)
    out /= np.linalg.norm(out)
    length = (0.08 + 0.06 * rng.random()) if th < 0.6 else (0.13 + 0.06 * hang + 0.08 * rng.random())
    spikes.append((base, base + out * length, rng.uniform(0.075, 0.1)))
# side locks: frame the face, down to about the cheeks
for sx in (1, -1):
    for k, (ph, top) in enumerate(((0.82, 0.10), (0.95, 0.02), (1.05, -0.06))):
        a = ph * sx
        base = HEAD_C + np.array([math.sin(a) * HEAD_R[0], top, math.cos(a) * HEAD_R[2]]) * [1.04, 1, 1.04]
        tip = base + [0.08 * sx, -0.2 - 0.03 * k, 0.02]
        spikes.append((base, tip, 0.07))
# the fringe: wide clumps over the forehead, ending above the eyes
nf = int(6 * DETAIL) + 2
for k in range(nf):
    x = -0.2 + 0.4 * k / (nf - 1)
    z = math.sqrt(max(0.0, 1 - (x / HEAD_R[0]) ** 2)) * HEAD_R[2]
    base = HEAD_C + [x, 0.24, z * 0.75]
    tip = HEAD_C + [x * 1.08 + rng.normal(0, 0.015), 0.11 + rng.uniform(-0.015, 0.015), z * 1.05 + 0.02]
    spikes.append((base, tip, 0.065))
for base, tip, r in spikes:
    P, T = cone(base, tip, r, max(4, seg(5)))
    add("hair", P, T, rigid("head"))

# ---- torso: tee shirt inside, open leather jacket over it
TORSO = [((0, 0.785, 0.0), 0.182, 0.122), ((0, 0.83, 0.0), 0.177, 0.117), ((0, 0.95, 0.0), 0.18, 0.12), ((0, 1.12, 0.0), 0.195, 0.125),
         ((0, 1.24, 0.0), 0.2, 0.12), ((0, 1.30, 0.0), 0.11, 0.08)]
torso_w = by_y([(0.86, "hips"), (1.0, "spine"), (1.16, "chest"), (1.31, "neck")])
P, T = tube([(c, rx * 0.97, rz * 0.97) for c, rx, rz in TORSO], seg(16))
add("shirt", P, T, torso_w)
JACKET = [((0, 0.74, 0.0), 0.218, 0.158), ((0, 0.80, 0.0), 0.21, 0.15), ((0, 0.95, 0.0), 0.205, 0.145),
          ((0, 1.12, 0.0), 0.215, 0.15), ((0, 1.25, 0.0), 0.215, 0.14), ((0, 1.31, 0.0), 0.13, 0.1)]
P, T = tube(JACKET, seg(20), gap=(0, 0.42))
add("jacket", P, T, torso_w)
# -- details that lie on the jacket: lapels, zips, snaps, pocket, belt
def jacket_z(x, y, front=True, rings=None, xc=0.0):
    """The jacket's surface depth at (x, y), on the front (+z) or back.
    Other round surfaces can be given as rings centred on x = xc."""
    rings = sorted(rings or JACKET, key=lambda r: r[0][1])
    x = x - xc
    ys = [r[0][1] for r in rings]
    y = min(max(y, ys[0]), ys[-1])
    for k in range(len(rings) - 1):
        if ys[k] <= y <= ys[k + 1]:
            t = (y - ys[k]) / (ys[k + 1] - ys[k])
            rx = rings[k][1] * (1 - t) + rings[k + 1][1] * t
            rz = rings[k][2] * (1 - t) + rings[k + 1][2] * t
            break
    v = max(0.0, 1 - (x / rx) ** 2)
    return (1 if front else -1) * rz * math.sqrt(v)


def patch(mat, poly, wfn, lift=0.004, thick=0.008, front=True, rings=None, xc=0.0):
    """A flat piece (lapel, pocket, zip...) lying on the jacket: poly is a
    convex outline in (x, y); it is wrapped onto the surface and given a
    little thickness so it catches the light."""
    poly = list(poly)
    n = len(poly)
    sgn = 1 if front else -1
    P = []
    for off in (lift, lift + thick):
        for x, y in poly:
            P.append([x, y, jacket_z(x, y, front, rings, xc) + sgn * off])
    cx = sum(p[0] for p in poly) / n
    cy = sum(p[1] for p in poly) / n
    top = len(P)
    P.append([cx, cy, jacket_z(cx, cy, front, rings, xc) + sgn * (lift + thick)])
    T = []
    for k in range(n):
        a, b = k, (k + 1) % n
        T.append((top, n + a, n + b))
        T += [(a, b, n + a), (b, n + b, n + a)]
    P, T = np.array(P), np.array(T)
    # face outward: away from the body's centre line
    fixed = []
    for t in T:
        A, B, C = P[t]
        m = (A + B + C) / 3
        if np.dot(np.cross(B - A, C - A), m - np.array([xc, cy, 0])) < 0:
            t = t[[0, 2, 1]]
        fixed.append(t)
    add(mat, P, np.array(fixed), wfn)


def strip(mat, a, b, width, wfn, lift=0.006, thick=0.006, front=True, rings=None):
    """A thin straight strip on the jacket from a=(x,y) to b=(x,y), in a few
    pieces so it follows the curve."""
    a, b = np.array(a, float), np.array(b, float)
    d = b - a
    nrm = np.array([-d[1], d[0]]) / np.linalg.norm(d) * width / 2
    pieces = 4
    for k in range(pieces):
        p0 = a + d * k / pieces
        p1 = a + d * (k + 1) / pieces
        patch(mat, [p0 - nrm, p1 - nrm, p1 + nrm, p0 + nrm], wfn, lift, thick, front, rings)


upper_w = by_y([(0.86, "hips"), (1.0, "spine"), (1.16, "chest")])
EDGE = 0.205 * math.sin(0.42)          # x of the jacket's open edges
for sx in (1, -1):
    # lapels fold back from the open edge: a wide notch lapel on each side
    patch("trim", [(sx * (EDGE - 0.004), 1.02), (sx * 0.165, 1.17), (sx * 0.15, 1.235), (sx * 0.085, 1.29), (sx * (EDGE - 0.002), 1.2)],
          rigid("chest"), lift=0.003, thick=0.012)
    # zip teeth down each open edge, below the lapels
    strip("zip", (sx * (EDGE - 0.002), 0.775), (sx * (EDGE - 0.002), 1.03), 0.009, upper_w, lift=0.004)
    # snaps on the lapel points
    P, T, N = ellipsoid((sx * 0.155, 1.175, jacket_z(0.155, 1.175) + 0.016), (0.009, 0.009, 0.006), 8, 5)
    add("zip", P, T, rigid("chest"), normals=N)
    # the hand pockets the hands go into: a dark slit with a zip
    strip("pocket", (sx * 0.15, 0.82), (sx * 0.198, 0.94), 0.02, upper_w, lift=0.002, thick=0.003)
    strip("zip", (sx * 0.141, 0.825), (sx * 0.189, 0.945), 0.005, upper_w, lift=0.006, thick=0.004)
# chest pocket zip, on his left (the sheet's "asymmetric" detail)
strip("zip", (0.115, 1.12), (0.175, 1.05), 0.007, rigid("chest"))
# collar: stands up behind the neck, open at the front
P, T = tube([((0, 1.27, -0.02), 0.15, 0.11), ((0, 1.35, -0.03), 0.13, 0.095)], seg(16), gap=(0, 0.7))
add("trim", P, T, rigid("chest"))
# the belt at the hem, with a silver buckle on his right
P, T = tube([((0, 0.728, 0.0), 0.225, 0.166), ((0, 0.775, 0.0), 0.221, 0.162)], seg(20), gap=(0, 0.42))
add("trim", P, T, rigid("hips"))
P, T = box((-0.026, -0.022, -0.004), (0.026, 0.022, 0.006))
bx = -0.175
P = P + [bx, 0.751, jacket_z(abs(bx), 0.76) + 0.03]
add("zip", P, T, rigid("hips"))
P, T = box((-0.016, -0.012, 0.0), (0.016, 0.012, 0.008))
P = P + [bx, 0.751, jacket_z(abs(bx), 0.76) + 0.034]
add("trim", P, T, rigid("hips"))
# a yoke seam across the back
strip("trim", (-0.2, 1.17), (0.2, 1.17), 0.012, rigid("chest"), lift=0.002, thick=0.004, front=False)

# ---- arms: leather sleeves with a bend at the elbow, skin hands
for side, sx in (("L", 1), ("R", -1)):
    sh, el, wr = BPOS["upperarm_" + side], BPOS["forearm_" + side], BPOS["hand_" + side]
    w = lambda p, sh=sh, el=el, wr=wr, side=side: (
        chain("upperarm_" + side, "forearm_" + side, el, wr - sh, 0.06)(p)
        if np.dot(p - el, wr - el) < 0.6 * np.linalg.norm(wr - el) ** 2
        else [("forearm_" + side, 1)])
    rings = [(sh + [-0.02 * sx, 0.03, 0], 0.075, 0.075), (sh + (el - sh) * 0.15, 0.074, 0.074), (el, 0.064, 0.066),
             (el + (wr - el) * 0.75, 0.06, 0.06), (wr + [0, 0.035, 0], 0.066, 0.066), (wr + [0, 0.01, 0], 0.066, 0.066)]
    P, T = tube(rings, seg(10))
    add("jacket", P, T, w)
    # shoulder cap so the sleeve meets the jacket body cleanly
    P, T, N = ellipsoid(sh + [-0.01 * sx, 0.0, 0], (0.085, 0.07, 0.08), seg(10), seg(6))
    add("jacket", P, T, rigid("upperarm_" + side), normals=N)
    # cuff: a band at the wrist with a short silver zip on the outside
    cuff_c = el + (wr - el) * 0.9
    P, T = tube([(cuff_c - (wr - el) * 0.07, 0.068, 0.068), (wr + [0, 0.03, 0], 0.07, 0.07)], seg(10))
    add("trim", P, T, rigid("forearm_" + side))
    P, T = box((-0.004, -0.05, -0.006), (0.004, 0.012, 0.006))
    P = P + wr + [0.072 * sx, 0.045, 0]
    add("zip", P, T, rigid("forearm_" + side))
    # hand: palm and four fingers as one rounded mitten, with a thumb
    P, T, N = ellipsoid(wr + [0, -0.045, 0.0], (0.036, 0.05, 0.048), seg(10), seg(7))
    add("skin", P, T, rigid("hand_" + side), normals=N)
    P, T, N = ellipsoid(wr + [0.002 * sx, -0.1, 0.004], (0.03, 0.04, 0.042), seg(10), seg(6))
    add("skin", P, T, rigid("hand_" + side), normals=N)
    P, T, N = ellipsoid(wr + [-0.004 * sx, -0.05, 0.05], (0.016, 0.034, 0.017), seg(6), seg(4))
    add("skin", P, T, rigid("hand_" + side), normals=N)

# ---- sneakers: black canvas high-ish tops on a white rubber sole, white
# toe cap and laces. Built by lofting a rounded footprint upward.
SHOE_LEN_BACK, SHOE_LEN_FRONT, SHOE_W = 0.105, 0.23, 0.076   # from the ankle, metres


def footprint(n, grow=0.0, front=SHOE_LEN_FRONT, back=SHOE_LEN_BACK, w=SHOE_W):
    """Rounded sneaker outline (x, z) around the ankle, widest at the ball."""
    pts = []
    for k in range(n):
        a = 2 * math.pi * k / n
        c, sn = math.cos(a), math.sin(a)
        z = (front if c > 0 else back) * math.copysign(abs(c) ** 0.8, c)
        # narrower heel, broad round toe
        width = w * (0.82 + 0.18 * max(0.0, z / front)) if z > -0.02 else w * 0.8
        x = width * math.copysign(abs(sn) ** 0.75, sn)
        pts.append((x + math.copysign(grow, x), z + math.copysign(grow, z)))
    return pts


def add_sneaker(f, side):
    bone = "foot_" + side
    ground = f[1] - 0.09                      # the foot bone sits 9 cm up
    n = max(12, seg(20))
    # sole: an extruded outline, a touch bigger than the upper
    out = footprint(n, grow=0.008)
    P, T = [], []
    for y in (ground, ground + 0.04):
        for x, z in out:
            P.append([f[0] + x, y, f[2] + z])
    for k in range(n):
        a, b = k, (k + 1) % n
        T += [(a, b, n + a), (b, n + b, n + a)]
    for ring, flip in ((0, False), (1, True)):
        ci = len(P)
        P.append([f[0], ground + 0.04 * ring, f[2] + 0.05])
        for k in range(n):
            a, b = ring * n + k, ring * n + (k + 1) % n
            T.append((ci, a, b) if flip else (ci, b, a))
    P, T = np.array(P), np.array(T)
    fixed = []
    cen = np.array([f[0], ground + 0.02, f[2] + 0.05])
    for t in T:
        a, b, c = P[t]
        if np.dot(np.cross(b - a, c - a), (a + b + c) / 3 - cen) < 0:
            t = t[[0, 2, 1]]
        fixed.append(t)
    # a flat-shaded sole edge reads better: split it from the top and bottom
    add("sole", P, np.array(fixed), rigid(bone))
    # upper: rings from the sole up to the collar; the toe slopes down
    rings = 6
    P, T = [], []
    for r in range(rings + 1):
        h = r / rings
        ring = footprint(n, front=SHOE_LEN_FRONT * (1 - 0.55 * h ** 1.6) - 0.005,
                         back=SHOE_LEN_BACK * (1 - 0.12 * h) - 0.004, w=SHOE_W * (1 - 0.3 * h ** 2) - 0.004)
        for x, z in ring:
            top = 0.075 + 0.075 * smooth01((0.11 - z) / 0.2)   # low toe, tall heel collar
            P.append([f[0] + x, ground + 0.04 + h * top, f[2] + z])
    cap = set()       # quads of the rubber toe cap: the tip, bottom rows only
    for r in range(rings):
        for k in range(n):
            a, b = r * n + k, r * n + (k + 1) % n
            zc = (P[a][2] + P[b][2]) / 2 - f[2]
            if r < 3 and zc > SHOE_LEN_FRONT * 0.62:
                cap.add(len(T)); cap.add(len(T) + 1)
            T += [(a, b, a + n), (b, b + n, a + n)]
    ci = len(P)
    P.append([f[0], ground + 0.04 + 0.13, f[2] - 0.01])
    for k in range(n):
        a, b = rings * n + k, rings * n + (k + 1) % n
        T.append((ci, a, b))
    P, T = np.array(P), np.array(T)
    cen = np.array([f[0], ground + 0.08, f[2] + 0.04])
    black, white = [], []
    for ti, t in enumerate(T):
        a, b, c = P[t]
        if np.dot(np.cross(b - a, c - a), (a + b + c) / 3 - cen) < 0:
            t = t[[0, 2, 1]]
        (white if ti in cap else black).append(t)
    add("sneaker", P, np.array(black), rigid(bone))
    add("white", P, np.array(white), rigid(bone))
    # laces: little white bars up the instep
    for k in range(3):                  # the upper ones would sit under the jeans
        z = 0.13 - 0.026 * k
        y = ground + 0.04 + 0.075 + 0.075 * smooth01((0.11 - z) / 0.2) * (1 - 0.55 * 0) - 0.004
        y = ground + 0.04 + (0.075 + 0.075 * smooth01((0.11 - z) / 0.2)) * 0.83
        Pl, Tl = box((-0.03, -0.004, -0.006), (0.03, 0.006, 0.006))
        Pl = Pl + [f[0], y, f[2] + z]
        add("white", Pl, Tl, rigid(bone))


# ---- legs: loose jeans, wide at the hem
# The seat: from a waistband tucked under the tee's hem, out over the hips,
# then rounding off between the legs (no flat bottom to poke out).
PELVIS = [((0, 0.875, 0.0), 0.158, 0.098), ((0, 0.80, 0.0), 0.165, 0.105), ((0, 0.75, -0.008), 0.176, 0.105),
          ((0, 0.715, -0.016), 0.15, 0.088), ((0, 0.695, -0.022), 0.09, 0.062), ((0, 0.685, -0.024), 0.035, 0.03),
          ((0, 0.682, -0.024), 0.008, 0.008)]
P, T = tube(PELVIS, seg(18), closed_ends=False)
add("jeans", P, T, rigid("hips"))
# the fly seam down the front, seen in the jacket's opening
strip("denim_dark", (0.0, 0.83), (0.01, 0.72), 0.012, rigid("hips"), lift=0.002, thick=0.003, rings=PELVIS)


def leg_w(side):
    """Upper legs bend from the hip: the top of each leg stays with the hips
    and hands over to the thigh, then the knee blends thigh into shin."""
    kn, an, hp = BPOS["shin_" + side], BPOS["foot_" + side], BPOS["thigh_" + side]
    knee = chain("thigh_" + side, "shin_" + side, kn, an - hp, 0.07)

    def f(p):
        t = smooth01((0.84 - p[1]) / 0.15)       # 0 at the waist, 1 below the seat
        return [("hips", 1 - t)] + [(b, w * t) for b, w in knee(p)]
    return f


for side, sx in (("L", 1), ("R", -1)):
    hp, kn, an = BPOS["thigh_" + side], BPOS["shin_" + side], BPOS["foot_" + side]
    rings = [(hp + [-0.02 * sx, 0.06, 0], 0.085, 0.095), (hp, 0.095, 0.105), (kn, 0.095, 0.1), (kn + (an - kn) * 0.6, 0.1, 0.105),
             (an + [0.012 * sx, 0.045, 0], 0.108, 0.113)]
    P, T = tube(rings, seg(12), closed_ends=False)
    add("jeans", P, T, leg_w(side))
    # back patch pockets, on the back of each leg just under the jacket
    legc = 0.105 * sx - 0.008 * sx
    leg_rings = [((0, 0.44, 0), 0.095, 0.1), ((0, 0.78, 0), 0.095, 0.105), ((0, 0.84, 0), 0.085, 0.095)]
    patch("denim_dark", [(legc - 0.045, 0.725), (legc + 0.045, 0.725), (legc + 0.042, 0.65), (legc, 0.628), (legc - 0.042, 0.65)],
          leg_w(side), lift=0.002, thick=0.003, front=False, rings=leg_rings, xc=legc)
    # hem: a short open ring flaring out over the shoe
    P, T = tube([(an + [0.012 * sx, 0.055, 0], 0.108, 0.113), (an + [0.012 * sx, 0.025, 0.0], 0.115, 0.12)], seg(12), closed_ends=False)
    add("jeans", P, T, rigid("shin_" + side))
    add_sneaker(BPOS["foot_" + side] + [0.012 * sx, 0, 0], side)


# ------------------------------------------------------------------ face texture
def face_texture(n):
    s = 4                     # draw big, shrink smoothly
    W = n * s
    img = Image.new("RGB", (W, W), tuple(int(c * 255) for c in hexcol(COL["skin"])))
    d = ImageDraw.Draw(img)
    # (the eyes and mouth are separate strokes with expressions: see FACE below)
    # a touch of blush
    for x in (0.2, 0.8):
        d.ellipse([W * (x - 0.06), W * 0.53, W * (x + 0.06), W * 0.58], fill=(238, 196, 170))
    img = img.resize((n, n), Image.LANCZOS)
    b = io.BytesIO()
    img.save(b, "PNG")
    return b.getvalue(), img


# ------------------------------------------------------------------ face
# The eyes and mouth are thin strokes lying on the face, so they can change:
# shape keys (glTF morph targets) "happy", "angry", "surprised" and "blink",
# the names Driftwide looks for. Features not showing are folded into a
# point inside the head; a shape key unfolds one set and folds another.
# x is the character's left (the viewer's right), y up from the head's middle.
def _on_face(x, y, lift=0.004):
    rx, ry, rz = HEAD_R
    v = max(0.0, 1 - (x / rx) ** 2 - (y / ry) ** 2)
    z = rz * math.sqrt(v)
    p = HEAD_C + np.array([x, y, z])
    n = np.array([x / rx ** 2, y / ry ** 2, z / rz ** 2])
    n /= np.linalg.norm(n)
    return p + n * lift, n


def _stroke(points, width, closed=False):
    """A ribbon along a polyline drawn on the face: (verts, normals, tris)."""
    pts = [np.array(p, float) for p in points]
    if closed:
        pts.append(pts[0])
    V, N, T = [], [], []
    for i, p in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        d = b - a
        d = d / (np.linalg.norm(d) or 1)
        side = np.array([-d[1], d[0]]) * width / 2
        for s in (1, -1):
            v, n = _on_face(*(p + side * s))
            V.append(v)
            N.append(n)
    for i in range(len(pts) - 1):
        a, b, c, d = 2 * i, 2 * i + 1, 2 * i + 2, 2 * i + 3
        T += [(a, b, c), (b, d, c)]
    return V, N, T


def _line(x0, y0, x1, y1, n=2):
    return [(x0 + (x1 - x0) * k / (n - 1), y0 + (y1 - y0) * k / (n - 1)) for k in range(n)]


EYE_Y, EYE_X, EYE_H, LINE_W = 0.048, 0.096, 0.053, 0.022
FACE = {
    # the sheet's neutral face: an I eye, an X eye, a wavy mouth
    "eyes": [_stroke(_line(-EYE_X, EYE_Y - EYE_H, -EYE_X, EYE_Y + EYE_H, 4), LINE_W),
             _stroke(_line(EYE_X - EYE_H, EYE_Y - EYE_H, EYE_X + EYE_H, EYE_Y + EYE_H, 4), LINE_W),
             _stroke(_line(EYE_X - EYE_H, EYE_Y + EYE_H, EYE_X + EYE_H, EYE_Y - EYE_H, 4), LINE_W)],
    "mouth": [_stroke([(x, -0.077 + math.sin((x + 0.082) / 0.164 * 4 * math.pi) * 0.0106)
                       for x in np.linspace(-0.082, 0.082, 25)], 0.016)],
    # happy: a smile
    "smile": [_stroke([(x, -0.062 - 0.032 * (1 - (x / 0.08) ** 2)) for x in np.linspace(-0.08, 0.08, 17)], 0.017)],
    # angry: frowning brows and a wobbly frown
    # (in place of the eyes, like the sheet: two fierce slanted strokes)
    "glare": [_stroke(_line(-EYE_X - 0.055, EYE_Y + 0.04, -EYE_X + 0.05, EYE_Y - 0.012, 3), 0.026),
              _stroke(_line(EYE_X - 0.05, EYE_Y - 0.012, EYE_X + 0.055, EYE_Y + 0.04, 3), 0.026),
              _stroke(_line(-EYE_X - 0.012, EYE_Y - 0.03, -EYE_X + 0.012, EYE_Y - 0.03, 2), 0.02),
              _stroke(_line(EYE_X - 0.012, EYE_Y - 0.03, EYE_X + 0.012, EYE_Y - 0.03, 2), 0.02)],
    "frown": [_stroke([(x, -0.1 + 0.026 * (1 - (x / 0.07) ** 2) + math.sin(x / 0.07 * 3 * math.pi) * 0.004)
                       for x in np.linspace(-0.07, 0.07, 17)], 0.016)],
    # surprised: a little o
    "o": [_stroke([(0.023 * math.cos(a), -0.088 + 0.026 * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 15)[:-1]],
                  0.012, closed=True)],
    # blink: both eyes shut
    "shut": [_stroke(_line(-EYE_X - 0.04, EYE_Y - 0.006, -EYE_X + 0.04, EYE_Y - 0.006, 3), 0.016),
             _stroke(_line(EYE_X - 0.045, EYE_Y - 0.006, EYE_X + 0.045, EYE_Y - 0.006, 3), 0.016)],
}
FACE_SHOWN = ("eyes", "mouth")
FACE_KEYS = {  # shape key -> (features it folds away, features it brings out)
    "happy": (("mouth",), ("smile",)),
    "angry": (("mouth", "eyes"), ("frown", "glare")),
    "surprised": (("mouth",), ("o",)),
    "blink": (("eyes",), ("shut",)),
}


def build_face():
    """The stroke mesh: positions as shown, normals, triangles, and one
    position delta array per shape key."""
    full, normals, tris, ranges = [], [], [], {}
    for name, strokes in FACE.items():
        start = len(full)
        for V, N, T in strokes:
            base = len(full)
            full += V
            normals += N
            tris += [(a + base, b + base, c + base) for a, b, c in T]
        ranges[name] = (start, len(full))
    full = np.array(full)
    folded = full.copy()
    for name, (a, b) in ranges.items():
        c = full[a:b].mean(axis=0)
        folded[a:b] = c - (c - HEAD_C) * 0.06      # a point just inside the head
    base = folded.copy()
    for name in FACE_SHOWN:
        a, b = ranges[name]
        base[a:b] = full[a:b]
    targets = {}
    for key, (hide, show) in FACE_KEYS.items():
        goal = base.copy()
        for name in hide:
            a, b = ranges[name]
            goal[a:b] = folded[a:b]
        for name in show:
            a, b = ranges[name]
            goal[a:b] = full[a:b]
        targets[key] = goal - base
    return base, np.array(normals), np.array(tris), targets


# ------------------------------------------------------------------ animation
def qmul(a, b):
    x1, y1, z1, w1 = a
    x2, y2, z2, w2 = b
    return np.array([w1 * x2 + x1 * w2 + y1 * z2 - z1 * y2,
                     w1 * y2 - x1 * z2 + y1 * w2 + z1 * x2,
                     w1 * z2 + x1 * y2 - y1 * x2 + z1 * w2,
                     w1 * w2 - x1 * x2 - y1 * y2 - z1 * z2])


def qaxis(ax, ang):
    s = math.sin(ang / 2)
    v = np.zeros(3); v["xyz".index(ax)] = s
    return np.array([v[0], v[1], v[2], math.cos(ang / 2)])


def euler(x=0.0, y=0.0, z=0.0):
    """Rotation applied X first, then Y, then Z (R = Rz Ry Rx)."""
    return qmul(qaxis("z", z), qmul(qaxis("y", y), qaxis("x", x)))


# Directions (IX faces +Z):
#   limb forward swing  = x < 0      (thighs, arms, forearm bend, foot toes up)
#   knee bend           = x > 0 on the shin
#   lean / nod forward  = x > 0 on spine, chest, head
#   left arm out        = z > 0, right arm out = z < 0
TAU = 2 * math.pi
REST_ARM_Z = {"L": 0.0, "R": 0.0}


def _rot(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def _solve_pocket():
    """Finds shoulder and elbow angles that put the left wrist in the jacket's
    front pocket (a small grid search; the right side mirrors it)."""
    sh, el, wr = BPOS["upperarm_L"], BPOS["forearm_L"], BPOS["hand_L"]
    target = np.array([0.18, 0.885, 0.058])
    best = None
    for ux in np.linspace(-0.4, 0.4, 17):
        for uz in np.linspace(-0.3, 0.3, 13):
            R1 = _rot(euler(x=ux, z=uz))
            e = sh + R1 @ (el - sh)
            for fx in np.linspace(-1.6, 0, 17):
                for fz in np.linspace(-0.8, 0.4, 13):
                    w = e + R1 @ _rot(euler(x=fx, z=fz)) @ (wr - el)
                    err = np.linalg.norm(w - target) + 0.05 * (abs(uz) + abs(fz))
                    if best is None or err < best[0]:
                        best = (err, ux, uz, fx, fz)
    return best[1:]


POCKET = None


def pockets(p, side, sway=0.0):
    """Hands in the jacket's front pockets (the sheet's reference pose)."""
    global POCKET
    if POCKET is None:
        POCKET = _solve_pocket()
    ux, uz, fx, fz = POCKET
    sx = 1 if side == "L" else -1
    p["upperarm_" + side] = euler(x=ux + sway, z=uz * sx)
    p["forearm_" + side] = euler(x=fx, z=fz * sx)
    p["hand_" + side] = euler(x=1.45, z=0.15 * sx)    # fingers into the pocket


def a_idle(t):
    p, tr = {}, {}
    b = math.sin(t * TAU)
    p["chest"] = euler(x=-0.02 * b)
    p["spine"] = euler(z=0.02 * math.sin(t * TAU * 0.5))
    p["head"] = euler(x=0.03 * b + 0.02, z=0.05 * math.sin(t * TAU * 0.5))
    p["hips"] = euler(z=-0.02 * math.sin(t * TAU * 0.5))
    tr["hips"] = (0.01 * math.sin(t * TAU * 0.5), 0.005 * b, 0)
    pockets(p, "L", 0.02 * b)
    pockets(p, "R", -0.02 * b)
    p["thigh_L"] = euler(z=0.03)
    p["thigh_R"] = euler(z=-0.05)
    return p, tr


def a_walk(t, run=False):
    p, tr = {}, {}
    s = math.sin(t * TAU)
    c = math.cos(t * TAU)
    amp = 0.75 if run else 0.45
    p["thigh_L"] = euler(x=-amp * s)
    p["thigh_R"] = euler(x=amp * s)
    # the knee bends while that leg swings forward (thigh angle rising, c > 0),
    # then straightens to land heel first; toes push off from behind
    p["shin_L"] = euler(x=(1.3 if run else 0.8) * max(0.0, c) ** 1.5 + 0.05)
    p["shin_R"] = euler(x=(1.3 if run else 0.8) * max(0.0, -c) ** 1.5 + 0.05)
    p["foot_L"] = euler(x=-0.25 * max(0.0, s) + 0.3 * max(0.0, -s))
    p["foot_R"] = euler(x=-0.25 * max(0.0, -s) + 0.3 * max(0.0, s))
    arm = 0.9 if run else 0.45
    p["upperarm_L"] = euler(x=arm * s, z=0.1)
    p["upperarm_R"] = euler(x=-arm * s, z=-0.1)
    p["forearm_L"] = euler(x=-(1.3 if run else 0.35) - 0.2 * max(0, -s))
    p["forearm_R"] = euler(x=-(1.3 if run else 0.35) - 0.2 * max(0, s))
    p["hips"] = euler(y=0.12 * s, x=0.12 if run else 0.0)
    p["chest"] = euler(y=-0.15 * s, x=0.05 if run else 0.0)
    p["head"] = euler(y=0.05 * s, x=-0.08 if run else 0.0)
    tr["hips"] = (0, (0.035 if run else 0.025) * abs(math.sin(t * TAU)) - (0.05 if run else 0.0), 0)
    return p, tr


def a_run(t):
    return a_walk(t, True)


def a_swim(t):
    # Front crawl, lying flat (Driftwide shows animated avatars as they are).
    # Each arm reaches forward, pulls down under the body to the hip and
    # swings back forward over the back.
    p, tr = {}, {}
    p["hips"] = euler(x=1.4)
    p["head"] = euler(x=-0.55, y=0.25 * math.sin(t * TAU))
    for side, ph, sx in (("L", 0.0, 1), ("R", 0.5, -1)):
        a = (t + ph) % 1.0
        p["upperarm_" + side] = euler(x=TAU * a, z=0.15 * sx)
        p["forearm_" + side] = euler(x=-0.4 * max(0.0, math.sin(a * TAU)))
    for side, ph in (("L", 0.0), ("R", 0.5)):
        k = math.sin((t * 3 + ph) * TAU)
        p["thigh_" + side] = euler(x=0.25 * k)
        p["shin_" + side] = euler(x=0.2 + 0.15 * k)
        p["foot_" + side] = euler(x=0.6)
    tr["hips"] = (0, 0, 0)
    return p, tr


def a_tread(t):
    p, tr = {}, {}
    s = math.sin(t * TAU)
    for side, sx, ph in (("L", 1, 0.0), ("R", -1, 0.5)):
        k = math.sin((t + ph) * TAU)
        p["thigh_" + side] = euler(x=-0.5 - 0.35 * k)
        p["shin_" + side] = euler(x=0.9 + 0.35 * k)
        p["upperarm_" + side] = euler(z=1.25 * sx, y=0.4 * s * sx)
        p["forearm_" + side] = euler(x=-0.3)
    p["head"] = euler(x=-0.1)
    tr["hips"] = (0, 0.03 * s, 0)
    return p, tr


def a_jump(t):
    p, tr = {}, {}
    s = math.sin(t * TAU)
    for side, sx in (("L", 1), ("R", -1)):
        p["thigh_" + side] = euler(x=-0.65 - 0.05 * s, z=0.08 * sx)
        p["shin_" + side] = euler(x=1.1 + 0.05 * s)
        p["foot_" + side] = euler(x=0.3)
        p["upperarm_" + side] = euler(x=-0.3, z=(1.9 + 0.1 * s) * sx)
        p["forearm_" + side] = euler(x=-0.5)
    p["head"] = euler(x=-0.15)
    p["chest"] = euler(x=0.1)
    tr["hips"] = (0, 0, 0)
    return p, tr


def a_fly(t):
    p, tr = {}, {}
    s = math.sin(t * TAU)
    p["hips"] = euler(x=1.35, z=0.06 * s)
    p["head"] = euler(x=-0.7)
    p["upperarm_R"] = euler(x=-2.95, z=-0.1)       # fist forward
    p["forearm_R"] = euler(x=-0.05)
    p["upperarm_L"] = euler(x=0.3, z=0.25)
    p["forearm_L"] = euler(x=-0.2)
    for side in ("L", "R"):
        p["thigh_" + side] = euler(x=0.05 + (0.08 * s if side == "L" else -0.08 * s))
        p["shin_" + side] = euler(x=0.15)
        p["foot_" + side] = euler(x=0.7)
    tr["hips"] = (0, 0, 0)
    return p, tr


def a_wave(t):
    p, tr = a_idle(t)
    w = math.sin(t * TAU * 3)
    # elbow out at shoulder height, forearm up, hand swinging side to side
    p["upperarm_R"] = euler(z=-1.3, x=-0.3)
    p["forearm_R"] = euler(z=-1.45 + 0.45 * w)
    p["hand_R"] = euler(z=0.15 * w)
    p["head"] = euler(z=0.12, x=-0.05)
    return p, tr


def a_dance(t):
    p, tr = {}, {}
    beat = math.sin(t * TAU * 2)
    bounce = abs(math.sin(t * TAU * 2))
    sway = math.sin(t * TAU)
    p["hips"] = euler(y=0.35 * sway, z=0.08 * sway)
    p["chest"] = euler(y=-0.2 * sway, x=0.05 * beat)
    p["head"] = euler(x=0.18 * beat, z=-0.1 * sway)
    for side, sx, ph in (("L", 1, 0.0), ("R", -1, 0.5)):
        k = math.sin((t * 2 + ph) * TAU)
        p["upperarm_" + side] = euler(x=-1.0 - 0.6 * k, z=0.35 * sx)
        p["forearm_" + side] = euler(x=-1.4 + 0.3 * k)
        p["thigh_" + side] = euler(x=-0.25 * bounce)
        p["shin_" + side] = euler(x=0.5 * bounce)
        p["foot_" + side] = euler(x=-0.25 * bounce)
    tr["hips"] = (0.03 * sway, -0.06 * bounce, 0)
    return p, tr


def a_sit(t):
    # pelvis about 0.47 m above the feet's origin, the height Driftwide's seats expect
    p, tr = {}, {}
    b = math.sin(t * TAU)
    for side, sx in (("L", 1), ("R", -1)):
        p["thigh_" + side] = euler(x=-1.55, z=0.06 * sx)
        p["shin_" + side] = euler(x=1.45 + 0.04 * math.sin((t + (0 if side == "L" else 0.5)) * TAU))
        p["upperarm_" + side] = euler(x=-0.35, z=0.12 * sx)
        p["forearm_" + side] = euler(x=-0.65)
    p["chest"] = euler(x=0.04 + 0.02 * b)
    p["head"] = euler(x=0.02 * b)
    tr["hips"] = (0, 0.49 - 0.80, -0.02)
    return p, tr


def a_fish(t):
    # rod held out in front in both hands (the game puts the rod in hand_R),
    # waiting, with the odd twitch of the wrist
    p, tr = {}, {}
    b = math.sin(t * TAU)
    p["upperarm_R"] = euler(x=-0.85 + 0.03 * b, z=0.05)
    p["forearm_R"] = euler(x=-0.55)
    p["hand_R"] = euler(x=-0.2 + 0.08 * max(0.0, math.sin(t * TAU * 3)) ** 8)
    p["upperarm_L"] = euler(x=-0.7, z=-0.12)
    p["forearm_L"] = euler(x=-0.9, z=-0.3)
    p["chest"] = euler(x=0.04 + 0.015 * b)
    p["head"] = euler(x=0.08, z=0.04 * math.sin(t * TAU * 0.5))
    p["thigh_L"] = euler(z=0.04)
    p["thigh_R"] = euler(z=-0.06, x=-0.08)
    tr["hips"] = (0, 0.004 * b, 0)
    return p, tr


ANIMS = [  # name, length (s), looping pose function
    ("idle", 3.0, a_idle), ("walk", 1.0, a_walk), ("run", 0.62, a_run), ("swim", 1.4, a_swim),
    ("tread", 1.6, a_tread), ("jump", 1.0, a_jump), ("fly", 1.6, a_fly), ("wave", 1.5, a_wave),
    ("dance", 2.0, a_dance), ("sit", 4.0, a_sit), ("fish", 3.0, a_fish),
]
FPS = 30


def sample(fn, length):
    n = max(2, int(round(length * FPS)))
    times = [length * k / n for k in range(n + 1)]
    frames = [fn(k / n) for k in range(n)]
    frames.append(frames[0])            # loops close exactly
    return times, frames


# ------------------------------------------------------------------ glTF writer
class GLB:
    def __init__(self):
        self.bin = bytearray()
        self.views, self.accs = [], []

    def view(self, data, target=None):
        while len(self.bin) % 4:
            self.bin.append(0)
        v = {"buffer": 0, "byteOffset": len(self.bin), "byteLength": len(data)}
        if target:
            v["target"] = target
        self.bin += data
        self.views.append(v)
        return len(self.views) - 1

    def acc(self, arr, ctype, typ, target=None, minmax=False, normalized=False):
        arr = np.ascontiguousarray(arr)
        vw = self.view(arr.tobytes(), target)
        a = {"bufferView": vw, "componentType": ctype, "count": int(arr.shape[0]), "type": typ}
        if normalized:
            a["normalized"] = True
        if minmax:
            flat = arr.reshape(arr.shape[0], -1)
            a["min"] = [float(x) for x in flat.min(axis=0)]
            a["max"] = [float(x) for x in flat.max(axis=0)]
        self.accs.append(a)
        return len(self.accs) - 1


def srgb_to_lin(c):
    return [(x / 12.92) if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


def build():
    g = GLB()
    png, face_img = face_texture(TEX)
    img_view = g.view(png)
    mats, mat_index = [], {}
    order = ["face", "skin", "hair", "jacket", "trim", "pocket", "shirt", "zip", "jeans", "denim_dark", "sneaker", "white", "sole"]
    for m in order:
        if m not in prims:
            continue
        pbr = {"metallicFactor": 0.0, "roughnessFactor": 0.65 if m == "jacket" else 0.95}
        if m == "face":
            pbr["baseColorTexture"] = {"index": 0}
            pbr["baseColorFactor"] = [1, 1, 1, 1]
        else:
            pbr["baseColorFactor"] = srgb_to_lin(hexcol(COL[m])) + [1.0]
        mat = {"name": m, "pbrMetallicRoughness": pbr}
        if m in ("jacket", "jeans", "hair"):
            mat["doubleSided"] = True     # open jacket front, trouser hems, hair edges
        mat_index[m] = len(mats)
        mats.append(mat)
    primitives = []
    tri_total = 0
    for m in order:
        if m not in prims:
            continue
        pr = prims[m]
        pos = np.concatenate(pr.pos).astype(np.float32)
        nrm = np.concatenate(pr.nrm).astype(np.float32)
        uv = np.concatenate(pr.uv).astype(np.float32)
        jn = np.concatenate(pr.jnt).astype(np.uint8)
        wt = np.concatenate(pr.wgt).astype(np.float32)
        idx = np.concatenate(pr.idx).astype(np.uint16 if len(pos) < 65536 else np.uint32).reshape(-1)
        tri_total += len(idx) // 3
        attrs = {
            "POSITION": g.acc(pos, 5126, "VEC3", 34962, minmax=True),
            "NORMAL": g.acc(nrm, 5126, "VEC3", 34962),
            "JOINTS_0": g.acc(jn, 5121, "VEC4", 34962),
            "WEIGHTS_0": g.acc(wt, 5126, "VEC4", 34962),
        }
        if m == "face":
            attrs["TEXCOORD_0"] = g.acc(uv, 5126, "VEC2", 34962)
        primitives.append({"attributes": attrs, "indices": g.acc(idx, 5123 if idx.dtype == np.uint16 else 5125, "SCALAR", 34963),
                           "material": mat_index[m], "mode": 4})

    # the face strokes: their own mesh, with the expression shape keys
    fpos, fnrm, ftris, ftargets = build_face()
    fj = np.tile(np.array([[BI["head"], 0, 0, 0]], np.uint8), (len(fpos), 1))
    fw = np.tile(np.array([[1, 0, 0, 0]], np.float32), (len(fpos), 1))
    mats.append({"name": "ink", "pbrMetallicRoughness": {"baseColorFactor": srgb_to_lin((0.094, 0.094, 0.118)) + [1.0],
                                                          "metallicFactor": 0.0, "roughnessFactor": 1.0}, "doubleSided": True})
    face_prim = {
        "attributes": {"POSITION": g.acc(fpos.astype(np.float32), 5126, "VEC3", 34962, minmax=True),
                       "NORMAL": g.acc(fnrm.astype(np.float32), 5126, "VEC3", 34962),
                       "JOINTS_0": g.acc(fj, 5121, "VEC4", 34962),
                       "WEIGHTS_0": g.acc(fw, 5126, "VEC4", 34962)},
        "indices": g.acc(ftris.astype(np.uint16).reshape(-1), 5123, "SCALAR", 34963),
        "material": len(mats) - 1, "mode": 4,
        "targets": [{"POSITION": g.acc(ftargets[k].astype(np.float32), 5126, "VEC3", 34962, minmax=True)} for k in FACE_KEYS],
    }
    tri_total += len(ftris)

    # nodes: the bones, then the skinned meshes
    nodes = []
    for name, parent, pos in BONES:
        local = np.array(pos) - (BPOS[parent] if parent else 0)
        nodes.append({"name": name, "translation": [float(x) for x in local]})
    for k, (name, parent, _) in enumerate(BONES):
        if parent:
            nodes[BI[parent]].setdefault("children", []).append(k)
    ibm = np.zeros((len(BONES), 16), np.float32)
    for k, (name, _, pos) in enumerate(BONES):
        m = np.eye(4)
        m[:3, 3] = -np.array(pos)
        ibm[k] = m.T.reshape(-1)     # column-major
    skin = {"joints": list(range(len(BONES))), "skeleton": 0, "inverseBindMatrices": g.acc(ibm, 5126, "MAT4")}
    mesh_node = len(nodes)
    nodes.append({"name": "IX", "mesh": 0, "skin": 0})
    nodes.append({"name": "IX_face", "mesh": 1, "skin": 0})

    animations = []
    for name, length, fn in ANIMS:
        times, frames = sample(fn, length)
        tacc = g.acc(np.array(times, np.float32), 5126, "SCALAR", minmax=True)
        samplers, channels = [], []
        used = set()
        for f in frames:
            used.update(f[0].keys())
        # every animation drives every bone, so switching never leaves a limb behind
        for bname, _, _ in BONES:
            if bname == "root":
                continue
            q = np.array([f[0].get(bname, np.array([0, 0, 0, 1.0])) for f in frames], np.float32)
            for k in range(1, len(q)):          # keep quaternions on one hemisphere
                if np.dot(q[k], q[k - 1]) < 0:
                    q[k] = -q[k]
            samplers.append({"input": tacc, "output": g.acc(q, 5126, "VEC4"), "interpolation": "LINEAR"})
            channels.append({"sampler": len(samplers) - 1, "target": {"node": BI[bname], "path": "rotation"}})
        rest = BPOS["hips"] - BPOS["root"]
        tr = np.array([rest + np.array(f[1].get("hips", (0, 0, 0))) for f in frames], np.float32)
        samplers.append({"input": tacc, "output": g.acc(tr, 5126, "VEC3"), "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers) - 1, "target": {"node": BI["hips"], "path": "translation"}})
        animations.append({"name": name, "samplers": samplers, "channels": channels})

    doc = {
        "asset": {"version": "2.0", "generator": "Driftwide make_ix.py"},
        "scene": 0,
        "scenes": [{"name": "IX", "nodes": [0, mesh_node, mesh_node + 1]}],
        "nodes": nodes,
        "meshes": [{"name": "IX", "primitives": primitives},
                   {"name": "IX_face", "primitives": [face_prim], "weights": [0.0] * len(FACE_KEYS),
                    "extras": {"targetNames": list(FACE_KEYS)}}],
        "skins": [skin],
        "materials": mats,
        "images": [{"bufferView": img_view, "mimeType": "image/png", "name": "ix_face"}],
        "samplers": [{"magFilter": 9728, "minFilter": 9728, "wrapS": 33071, "wrapT": 33071}],
        "textures": [{"sampler": 0, "source": 0}],
        "animations": animations,
        "accessors": g.accs,
        "bufferViews": g.views,
        "buffers": [{"byteLength": len(g.bin)}],
    }
    js = json.dumps(doc, separators=(",", ":")).encode()
    while len(js) % 4:
        js += b" "
    while len(g.bin) % 4:
        g.bin.append(0)
    total = 12 + 8 + len(js) + 8 + len(g.bin)
    out = struct.pack("<III", 0x46546C67, 2, total) + struct.pack("<II", len(js), 0x4E4F534A) + js \
        + struct.pack("<II", len(g.bin), 0x004E4942) + bytes(g.bin)
    with open(OUT, "wb") as f:
        f.write(out)
    face_img.save(OUT.rsplit(".", 1)[0] + "_face.png")
    allpos = np.concatenate([np.concatenate(p.pos) for p in prims.values()])
    lo, hi = allpos.min(axis=0), allpos.max(axis=0)
    print(f"{OUT}: {len(out) / 1024:.0f} KB, {tri_total} triangles, "
          f"size {hi[0] - lo[0]:.2f} x {hi[1] - lo[1]:.2f} x {hi[2] - lo[2]:.2f} m, "
          f"{len(BONES)} bones, animations: {', '.join(a[0] for a in ANIMS)}")


if __name__ == "__main__":
    build()
