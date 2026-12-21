#!/usr/bin/env python3
"""Reads a Driftwide avatar .glb back and renders posed frames (skinning,
z-buffer, texture) to a contact sheet, to check the model and animations
without a game engine.

    python3 preview.py IX.glb out.png [anim:time ...]
"""
import io
import json
import math
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

path, out = sys.argv[1], sys.argv[2]
shots = sys.argv[3:] or ["idle:0"]

b = open(path, "rb").read()
jlen = struct.unpack_from("<I", b, 12)[0]
doc = json.loads(b[20:20 + jlen])
binstart = 20 + jlen + 8
BIN = b[binstart:]

CT = {5126: np.float32, 5123: np.uint16, 5125: np.uint32, 5121: np.uint8}
NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def acc(i):
    a = doc["accessors"][i]
    v = doc["bufferViews"][a["bufferView"]]
    dt = CT[a["componentType"]]
    n = a["count"] * NC[a["type"]]
    arr = np.frombuffer(BIN, dt, n, v.get("byteOffset", 0) + a.get("byteOffset", 0))
    return arr.reshape(a["count"], NC[a["type"]]) if NC[a["type"]] > 1 else arr


nodes = doc["nodes"]
skin = doc["skins"][0]
joints = skin["joints"]
ibm = acc(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
parent = {}
for k, n in enumerate(nodes):
    for c in n.get("children", []):
        parent[c] = k

img_info = doc["images"][0]
v = doc["bufferViews"][img_info["bufferView"]]
tex = np.asarray(Image.open(io.BytesIO(BIN[v["byteOffset"]:v["byteOffset"] + v["byteLength"]])).convert("RGB"), float) / 255

prims = []
mesh_ids = sorted({n["mesh"] for n in nodes if "mesh" in n})
for mid in mesh_ids:
    names = doc["meshes"][mid].get("extras", {}).get("targetNames", [])
    for p in doc["meshes"][mid]["primitives"]:
        at = p["attributes"]
        mat = doc["materials"][p["material"]]
        pbr = mat["pbrMetallicRoughness"]
        col = np.array(pbr.get("baseColorFactor", [1, 1, 1, 1])[:3])
        col = np.where(col <= 0.0031308, col * 12.92, 1.055 * col ** (1 / 2.4) - 0.055)   # back to sRGB
        prims.append({
            "pos": acc(at["POSITION"]).astype(float), "nrm": acc(at["NORMAL"]).astype(float),
            "uv": acc(at["TEXCOORD_0"]).astype(float) if "TEXCOORD_0" in at else None,
            "j": acc(at["JOINTS_0"]).astype(int), "w": acc(at["WEIGHTS_0"]).astype(float),
            "idx": acc(p["indices"]).astype(int).reshape(-1, 3), "col": col,
            "tex": "baseColorTexture" in pbr, "double": mat.get("doubleSided", False),
            "targets": {names[i] if i < len(names) else str(i): acc(t["POSITION"]).astype(float)
                        for i, t in enumerate(p.get("targets", []))},
        })


def quat_mat(q):
    x, y, z, w = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def pose(anim_name, t):
    local = {}
    for k, n in enumerate(nodes):
        m = np.eye(4)
        m[:3, 3] = n.get("translation", [0, 0, 0])
        if "rotation" in n:
            m[:3, :3] = quat_mat(n["rotation"])
        local[k] = m
    anim = next(a for a in doc["animations"] if a["name"] == anim_name)
    rot, trans = {}, {}
    for ch in anim["channels"]:
        s = anim["samplers"][ch["sampler"]]
        times = acc(s["input"])
        vals = acc(s["output"])
        tt = t % times[-1]
        i = max(0, min(len(times) - 2, int(np.searchsorted(times, tt, "right") - 1)))
        f = (tt - times[i]) / (times[i + 1] - times[i])
        val = vals[i] * (1 - f) + vals[i + 1] * f
        if ch["target"]["path"] == "rotation":
            rot[ch["target"]["node"]] = val / np.linalg.norm(val)
        else:
            trans[ch["target"]["node"]] = val
    for k in local:
        if k in rot:
            local[k][:3, :3] = quat_mat(rot[k])
        if k in trans:
            local[k][:3, 3] = trans[k]
    glob = {}

    def g(k):
        if k not in glob:
            glob[k] = (g(parent[k]) if k in parent else np.eye(4)) @ local[k]
        return glob[k]
    return np.array([g(j) @ ibm[i] for i, j in enumerate(joints)])


def render(anim_name, t, yaw, W=300, H=420, shift=0.0, face=None, zoom=1.0, look_y=None):
    mats = pose(anim_name, t)
    cy, sy = math.cos(yaw), math.sin(yaw)
    R = np.array([[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
    img = np.ones((H, W, 3)) * np.array([0.93, 0.92, 0.88])
    zb = np.full((H, W), -1e9)
    scale = H / 2.4 * zoom
    light = np.array([0.4, 0.7, 0.6]); light /= np.linalg.norm(light)
    for p in prims:
        base = p["pos"].copy()
        for k, w in (face or {}).items():
            if k in p["targets"]:
                base = base + p["targets"][k] * w
        M = np.einsum("vk,vkab->vab", p["w"], mats[p["j"]])
        P = np.einsum("vab,vb->va", M[:, :3, :3], base) + M[:, :3, 3]
        N = np.einsum("vab,vb->va", M[:, :3, :3], p["nrm"])
        P = P @ R.T
        N = N @ R.T
        N /= np.linalg.norm(N, axis=1, keepdims=True) + 1e-9
        sx = W / 2 + (P[:, 0] + shift) * scale     # viewer at +Z looking toward -Z: +X is on the right
        syy = (H - 0.06 * H - P[:, 1] * scale) if look_y is None else (H / 2 - (P[:, 1] - look_y) * scale)
        for tri in p["idx"]:
            x = sx[tri]; y = syy[tri]; z = P[tri, 2]
            area = (x[1] - x[0]) * (y[2] - y[0]) - (x[2] - x[0]) * (y[1] - y[0])
            if abs(area) < 1e-9:
                continue
            if area > 0 and not p["double"]:
                continue       # back face (screen y points down)
            x0, x1 = int(max(0, math.floor(x.min()))), int(min(W - 1, math.ceil(x.max())))
            y0, y1 = int(max(0, math.floor(y.min()))), int(min(H - 1, math.ceil(y.max())))
            if x0 > x1 or y0 > y1:
                continue
            gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
            w0 = ((x[1] - gx) * (y[2] - gy) - (x[2] - gx) * (y[1] - gy)) / area
            w1 = ((x[2] - gx) * (y[0] - gy) - (x[0] - gx) * (y[2] - gy)) / area
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            zz = w0 * z[0] + w1 * z[1] + w2 * z[2]
            sub = zb[y0:y1 + 1, x0:x1 + 1]
            m = inside & (zz > sub)
            if not m.any():
                continue
            n = w0[..., None] * N[tri[0]] + w1[..., None] * N[tri[1]] + w2[..., None] * N[tri[2]]
            n /= np.linalg.norm(n, axis=-1, keepdims=True) + 1e-9
            if area > 0:
                n = -n
            shade = 0.45 + 0.55 * np.clip(n @ light, 0, 1)
            if p["tex"] and p["uv"] is not None:
                uv = w0[..., None] * p["uv"][tri[0]] + w1[..., None] * p["uv"][tri[1]] + w2[..., None] * p["uv"][tri[2]]
                th, tw = tex.shape[:2]
                c = tex[np.clip((uv[..., 1] * th).astype(int), 0, th - 1), np.clip((uv[..., 0] * tw).astype(int), 0, tw - 1)]
            else:
                c = np.broadcast_to(p["col"], gx.shape + (3,))
            rgb = c * shade[..., None]
            region = img[y0:y1 + 1, x0:x1 + 1]
            region[m] = rgb[m]
            sub[m] = zz[m]
    return Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8))


tiles = []
for s in shots:
    name, t, *rest = s.split(":")
    yaw = math.radians(float(rest[0])) if rest else 0.0
    im = render(name, float(t), yaw)
    d = ImageDraw.Draw(im)
    label = f"{name} {float(t):.2f}s" + (f" {rest[0]}°" if rest and rest[0] != "0" else "")
    d.text((8, 6), label, fill=(30, 30, 40))
    tiles.append(im)
cols = min(5, len(tiles))
rows = math.ceil(len(tiles) / cols)
sheet = Image.new("RGB", (cols * 300, rows * 420), (255, 255, 255))
for k, im in enumerate(tiles):
    sheet.paste(im, ((k % cols) * 300, (k // cols) * 420))
sheet.save(out)
print("wrote", out)
