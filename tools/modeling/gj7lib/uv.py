"""UV 岛打包：把各岛排进 0–1 方形，互不重叠，并拉伸到占满。"""
from __future__ import annotations

import itertools
import random

import numpy as np


def _skyline_pack(sizes, order, strip):
    """天际线算法（优先放最低、最靠左）。sizes: [(w, h)]，返回 [(x, y)]，放不下返回 None。"""
    sky = [(0.0, 0.0, strip)]  # (x, y, 宽)，按 x 排序
    out: list[tuple[float, float]] = [(0.0, 0.0)] * len(sizes)  # 按矩形编号索引，不是按放置顺序
    for k in order:
        w, h = sizes[k]
        best = None
        for i, (sx, _sy, _sw) in enumerate(sky):
            if sx + w > strip + 1e-9:
                continue
            y, rem, j = 0.0, w, i
            while rem > 1e-9 and j < len(sky):
                y = max(y, sky[j][1])
                rem -= sky[j][2]
                j += 1
            if rem > 1e-9:
                continue
            if best is None or (y, sx) < best[0]:
                best = ((y, sx), i)
        if best is None:
            return None
        (y, x), _ = best
        out[k] = (x, y)
        x1 = x + w
        new = []
        for sx, sy, sw in sky:
            ex = sx + sw
            if ex <= x + 1e-9 or sx >= x1 - 1e-9:
                new.append((sx, sy, sw))
                continue
            if sx < x - 1e-9:
                new.append((sx, sy, x - sx))
            if ex > x1 + 1e-9:
                new.append((x1, sy, ex - x1))
        new.append((x, y + h, w))
        new.sort()
        sky = new
    return out


def pack_islands(mesh, margin: float = 0.006, seed: int = 7) -> dict:
    """把 mesh.islands 排进 0–1，结果写回 mesh.uv。返回打包统计。"""
    islands = []
    for idx in mesh.islands:
        uv = np.array([mesh.uv[i] for i in idx], dtype=float)
        uv -= uv.min(axis=0)
        islands.append((idx, uv, tuple(uv.max(axis=0))))
    n = len(islands)
    sizes0 = [s for _, _, s in islands]

    orders = [
        sorted(range(n), key=lambda k: (-sizes0[k][1], -sizes0[k][0])),
        sorted(range(n), key=lambda k: (-sizes0[k][0], -sizes0[k][1])),
        sorted(range(n), key=lambda k: -(sizes0[k][0] * sizes0[k][1])),
        sorted(range(n), key=lambda k: -max(sizes0[k])),
    ]
    rng = random.Random(seed)
    if n <= 8:
        rots = list(itertools.product((0, 1), repeat=n))
    else:
        rots = [(0,) * n, (1,) * n]
        rots += [tuple(rng.getrandbits(1) for _ in range(n)) for _ in range(120)]
    wmax = max(w for w, _ in sizes0)
    wsum = sum(w for w, _ in sizes0)
    strips = np.geomspace(wmax, wsum, 28)

    best = None
    for rot in rots:
        sizes = [(h, w) if r else (w, h) for (w, h), r in zip(sizes0, rot)]
        for order in orders:
            for strip in strips:
                pos = _skyline_pack(sizes, order, float(strip))
                if pos is None:
                    continue
                used_w = max(pos[k][0] + sizes[k][0] for k in range(n))
                used_h = max(pos[k][1] + sizes[k][1] for k in range(n))
                score = max(used_w, used_h)  # 越小，纹素越密
                if best is None or score < best[0] - 1e-9:
                    best = (score, rot, pos, used_w, used_h)
    if best is None:
        raise RuntimeError("UV 打包失败")
    _, rot, pos, used_w, used_h = best

    for k, (idx, uv, _s) in enumerate(islands):
        if rot[k]:
            uv = uv[:, ::-1]
        uv = (uv + np.array(pos[k])) / np.array([used_w, used_h])
        uv = margin + uv * (1 - 2 * margin)
        for i, (u, v) in zip(idx, uv):
            mesh.uv[i] = (float(u), float(v))

    area = sum(w * h for w, h in sizes0)
    return {
        "islands": n,
        "fill": area / (used_w * used_h),            # 打包紧密度
        "stretch": max(used_w / used_h, used_h / used_w),  # 拉伸到正方形后的各向异性
    }
