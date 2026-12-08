"""GLB（glTF 2.0 二进制）写出、读回与自检。

写出和读回是两条独立的代码路径：自检只信任读回的数据，不复用构建期的内存状态。
"""
from __future__ import annotations

import json
import struct
from pathlib import Path

import numpy as np

from .specs import SIZE_TOLERANCE, TRI_MAX, TRI_MIN

_CT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_NC = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def _srgb_to_linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def write_glb(path, name, P, N, UV, T, base_color, metallic: float = 0.35, roughness: float = 0.5) -> None:
    """写一个只含单网格、单图元、单材质的 .glb。坐标为米；base_color 为 sRGB（与 Godot 的 Color 一致）。"""
    P = np.asarray(P, dtype="<f4")
    N = np.asarray(N, dtype="<f4")
    UV = np.asarray(UV, dtype="<f4")
    T = np.asarray(T)
    if len(P) < 65536:
        idx, idx_ct = T.astype("<u2"), 5123
    else:
        idx, idx_ct = T.astype("<u4"), 5125

    views, blob = [], bytearray()
    for i, buf in enumerate((P.tobytes(), N.tobytes(), UV.tobytes(), idx.tobytes())):
        views.append({
            "buffer": 0, "byteOffset": len(blob), "byteLength": len(buf),
            "target": 34963 if i == 3 else 34962,  # ELEMENT_ARRAY / ARRAY_BUFFER
        })
        blob += buf
        while len(blob) % 4:
            blob.append(0)

    gltf = {
        "asset": {"version": "2.0", "generator": "GJ7 procedural modeling (Python)"},
        "scene": 0,
        "scenes": [{"name": name, "nodes": [0]}],
        "nodes": [{"name": name, "mesh": 0}],
        "meshes": [{
            "name": name,
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2},
                "indices": 3, "material": 0, "mode": 4,
            }],
        }],
        "materials": [{
            "name": f"{name}_mat",
            "pbrMetallicRoughness": {
                "baseColorFactor": [_srgb_to_linear(float(c)) for c in base_color] + [1.0],
                "metallicFactor": metallic,
                "roughnessFactor": roughness,
            },
        }],
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": len(P), "type": "VEC3",
             "min": [float(v) for v in P.min(axis=0)], "max": [float(v) for v in P.max(axis=0)]},
            {"bufferView": 1, "componentType": 5126, "count": len(N), "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": len(UV), "type": "VEC2"},
            {"bufferView": 3, "componentType": idx_ct, "count": int(idx.size), "type": "SCALAR"},
        ],
        "bufferViews": views,
        "buffers": [{"byteLength": len(blob)}],
    }

    js = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(blob)
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<I4s", len(js), b"JSON"))
        f.write(js)
        f.write(struct.pack("<I4s", len(blob), b"BIN\x00"))
        f.write(blob)


def read_glb(path) -> dict:
    data = Path(path).read_bytes()
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2 or length != len(data):
        raise ValueError("不是合法的 glTF 2.0 二进制文件")
    off, chunks = 12, {}
    while off < len(data):
        clen, ctype = struct.unpack_from("<I4s", data, off)
        chunks[ctype] = data[off + 8: off + 8 + clen]
        off += 8 + clen
    js = json.loads(chunks[b"JSON"])
    blob = chunks[b"BIN\x00"]

    def acc(i):
        a = js["accessors"][i]
        v = js["bufferViews"][a["bufferView"]]
        dt = np.dtype(_CT[a["componentType"]])
        nc = _NC[a["type"]]
        start = v.get("byteOffset", 0) + a.get("byteOffset", 0)
        arr = np.frombuffer(blob, dtype=dt, count=a["count"] * nc, offset=start)
        return arr.reshape(a["count"], nc) if nc > 1 else arr

    prim = js["meshes"][0]["primitives"][0]
    at = prim["attributes"]
    T = acc(prim["indices"]).astype(np.int64).reshape(-1, 3)
    return {"json": js, "P": acc(at["POSITION"]).astype(np.float64),
            "N": acc(at["NORMAL"]).astype(np.float64),
            "UV": acc(at["TEXCOORD_0"]).astype(np.float64), "T": T}


# ── 几何检验 ────────────────────────────────────────────────

def _weld(P):
    """按位置合并顶点（0.1 微米精度），返回每个顶点对应的合并后编号。"""
    _, inv = np.unique(np.round(P / 1e-7).astype(np.int64), axis=0, return_inverse=True)
    return inv.reshape(-1)


def _count_hits(o, d, v0, e1, e2) -> int:
    """从 o 沿 d 发射线，统计穿过三角形的次数（Möller–Trumbore）。"""
    pvec = np.cross(d, e2)
    det = (e1 * pvec).sum(axis=1)
    ok = np.abs(det) > 1e-14
    inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
    tvec = o - v0
    u = (tvec * pvec).sum(axis=1) * inv
    qvec = np.cross(tvec, e1)
    v = (d * qvec).sum(axis=1) * inv
    t = (e2 * qvec).sum(axis=1) * inv
    return int((ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 1e-9)).sum())


def first_hit(P, T, origin, direction):
    """返回射线最近命中的 (距离, 三角形编号)，未命中返回 None。"""
    v0 = P[T[:, 0]]
    e1, e2 = P[T[:, 1]] - v0, P[T[:, 2]] - v0
    o, d = np.asarray(origin, dtype=float), np.asarray(direction, dtype=float)
    pvec = np.cross(d, e2)
    det = (e1 * pvec).sum(axis=1)
    ok = np.abs(det) > 1e-14
    inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
    tvec = o - v0
    u = (tvec * pvec).sum(axis=1) * inv
    qvec = np.cross(tvec, e1)
    v = (d * qvec).sum(axis=1) * inv
    t = (e2 * qvec).sum(axis=1) * inv
    hit = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 1e-9)
    if not hit.any():
        return None
    i = int(np.argmin(np.where(hit, t, np.inf)))
    return float(t[i]), i


def _odd_normals(P, T, gn) -> int:
    """沿每个面的法线向"外"发射线：封闭曲面上命中次数应为偶数，奇数说明法线指向实体内部。"""
    v0 = P[T[:, 0]]
    e1, e2 = P[T[:, 1]] - v0, P[T[:, 2]] - v0
    rng = np.random.default_rng(1)
    odd = 0
    for i in range(len(T)):
        good = False
        for attempt in range(8):
            if attempt == 0:
                p = (P[T[i, 0]] + P[T[i, 1]] + P[T[i, 2]]) / 3
            else:  # 落在棱上的射线可能漏计，换三角形内的随机点重试
                w = rng.dirichlet((1.0, 1.0, 1.0))
                p = w[0] * P[T[i, 0]] + w[1] * P[T[i, 1]] + w[2] * P[T[i, 2]]
            if _count_hits(p + gn[i] * 1e-6, gn[i], v0, e1, e2) % 2 == 0:
                good = True
                break
        odd += not good
    return odd


def _manifold(P, T):
    inv = _weld(P)
    directed: dict[tuple[int, int], int] = {}
    degenerate = 0
    for a, b, c in T:
        wa, wb, wc = int(inv[a]), int(inv[b]), int(inv[c])
        if wa == wb or wb == wc or wa == wc:
            degenerate += 1
            continue
        for u, v in ((wa, wb), (wb, wc), (wc, wa)):
            directed[(u, v)] = directed.get((u, v), 0) + 1
    boundary = sum(1 for (u, v) in directed if (v, u) not in directed)
    nonmanifold = sum(1 for n in directed.values() if n > 1)
    return boundary, nonmanifold, degenerate


def _uv_overlap(UV, T, res: int = 512):
    """把 UV 三角形栅格化到 res×res，统计被覆盖两次及以上的像素和总覆盖率。"""
    counts = np.zeros((res, res), dtype=np.int32)
    for a, b, c in T:
        p = UV[[a, b, c]] * res
        d = p - p.mean(axis=0)
        # 向质心收缩 0.35 像素，避免共边的相邻三角形在边上重复计数
        p = p.mean(axis=0) + d * np.maximum(1 - 0.35 / np.maximum(np.linalg.norm(d, axis=1, keepdims=True), 1e-9), 0)
        xmin, xmax = max(int(np.floor(p[:, 0].min())), 0), min(int(np.ceil(p[:, 0].max())), res - 1)
        ymin, ymax = max(int(np.floor(p[:, 1].min())), 0), min(int(np.ceil(p[:, 1].max())), res - 1)
        if xmin > xmax or ymin > ymax:
            continue
        X, Y = np.meshgrid(np.arange(xmin, xmax + 1) + 0.5, np.arange(ymin, ymax + 1) + 0.5)
        den = (p[1, 0] - p[0, 0]) * (p[2, 1] - p[0, 1]) - (p[2, 0] - p[0, 0]) * (p[1, 1] - p[0, 1])
        if abs(den) < 1e-9:
            continue
        w0 = ((p[1, 0] - X) * (p[2, 1] - Y) - (p[2, 0] - X) * (p[1, 1] - Y)) / den
        w1 = ((p[2, 0] - X) * (p[0, 1] - Y) - (p[0, 0] - X) * (p[2, 1] - Y)) / den
        counts[ymin:ymax + 1, xmin:xmax + 1] += (w0 >= 0) & (w1 >= 0) & (w0 + w1 <= 1)
    return int((counts >= 2).sum()), float((counts >= 1).sum()) / (res * res)


def check_glb(path, size_mm) -> list[tuple[bool, str, str]]:
    """按需求书第 8 节的验收清单逐项检查，返回 (是否通过, 项目, 实测)。"""
    d = read_glb(path)
    js, P, N, UV, T = d["json"], d["P"], d["N"], d["UV"], d["T"]
    rows: list[tuple[bool, str, str]] = []

    def row(ok, label, detail=""):
        rows.append((bool(ok), label, detail))

    # 结构
    prims = js["meshes"][0]["primitives"]
    row(len(js.get("nodes", [])) == 1 and len(js.get("meshes", [])) == 1 and len(prims) == 1,
        "文件内只有 1 个网格对象",
        f"节点 {len(js.get('nodes', []))}，网格 {len(js.get('meshes', []))}，图元 {len(prims)}")
    row(len(js.get("materials", [])) == 1, "材质槽 = 1", f"{len(js.get('materials', []))} 个")
    extra = [k for k in ("animations", "skins", "cameras", "images", "textures",
                         "extensionsUsed", "extensionsRequired") if js.get(k)]
    row(not extra, "无动画 / 骨骼 / 摄像机 / 灯光 / 贴图", "无" if not extra else "发现：" + "、".join(extra))

    # 面数
    row(TRI_MIN <= len(T) <= TRI_MAX, "面数 300–1500", f"{len(T)} 个三角面")

    # 尺寸与原点
    mn, mx = P.min(axis=0), P.max(axis=0)
    size = (mx - mn) / 1e-3
    center = (mx + mn) / 2 / 1e-3
    target = np.asarray(size_mm, dtype=float)
    err = np.abs(size - target) / target
    row(err.max() <= SIZE_TOLERANCE, "包围盒尺寸误差 ≤ 5%",
        "实测 " + " × ".join(f"{v:.2f}" for v in size) + " mm；误差 "
        + " / ".join(f"{e * 100:.1f}%" for e in err))
    row(np.abs(center).max() <= 0.01, "原点在包围盒中心",
        "中心偏移 " + " / ".join(f"{v:.4f}" for v in center) + " mm")

    # 法线
    length = np.linalg.norm(N, axis=1)
    row(np.abs(length - 1).max() < 1e-3, "法线为单位向量", f"长度 {length.min():.4f}–{length.max():.4f}")
    v0, v1, v2 = P[T[:, 0]], P[T[:, 1]], P[T[:, 2]]
    g = np.cross(v1 - v0, v2 - v0)
    area = np.linalg.norm(g, axis=1)
    row(area.min() > 1e-12, "无退化三角形", f"最小面积 {area.min() * 1e6:.4f} mm²")
    gn = g / area[:, None]
    vn = N[T[:, 0]] + N[T[:, 1]] + N[T[:, 2]]
    vn /= np.linalg.norm(vn, axis=1, keepdims=True)
    dots = (gn * vn).sum(axis=1)
    row(dots.min() > 0, "绕序与法线一致",
        f"面法线与顶点法线最大夹角 {np.degrees(np.arccos(np.clip(dots.min(), -1, 1))):.1f}°")
    odd = _odd_normals(P, T, gn)
    row(odd == 0, "法线朝外（射线奇偶检验）", f"{odd} / {len(T)} 个面指向实体内部")

    # 拓扑
    boundary, nonmanifold, degenerate = _manifold(P, T)
    row(boundary == 0 and nonmanifold == 0 and degenerate == 0, "封闭流形，无内部面",
        f"开放边 {boundary}，非流形边 {nonmanifold}，退化面 {degenerate}")

    # UV
    row(UV.min() >= 0 and UV.max() <= 1, "UV 在 0–1 范围内", f"[{UV.min():.3f}, {UV.max():.3f}]")
    overlap, cover = _uv_overlap(UV, T)
    row(overlap == 0, "UV 无重叠", f"512×512 栅格下重叠像素 {overlap} 个")
    row(cover >= 0.5, "UV 占满 0–1", f"覆盖率 {cover * 100:.1f}%")
    return rows
