"""极简软件光栅器：正交相机 + Z 缓冲 + 兰伯特 / 高光着色，用来出预览图。

不依赖任何渲染引擎或建模软件，只用 numpy + Pillow。
"""
from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageFont


def _unit(v):
    v = np.asarray(v, dtype=float)
    return v / np.linalg.norm(v)


class Camera:
    """正交相机。az：绕 Y 轴从 +Z 转向 +X 的角度（0 = 从枪身右侧看）；el：仰角。"""

    def __init__(self, az_deg: float, el_deg: float, width: int, height: int, up=(0.0, 1.0, 0.0)) -> None:
        az, el = math.radians(az_deg), math.radians(el_deg)
        self.to_cam = np.array([math.sin(az) * math.cos(el), math.sin(el), math.cos(az) * math.cos(el)])
        self.fwd = -self.to_cam
        self.right = _unit(np.cross(self.fwd, up))
        self.up = np.cross(self.right, self.fwd)
        self.w, self.h = width, height
        self.mid = np.zeros(2)  # 画面中心对应的 (右, 上) 世界坐标
        self.scale = 1.0        # 像素 / 米

    def fit(self, points, pad: float = 0.08) -> "Camera":
        q = np.asarray(points, dtype=float)
        a, b = q @ self.right, q @ self.up
        self.mid = np.array([(a.min() + a.max()) / 2, (b.min() + b.max()) / 2])
        bw, bh = max(a.max() - a.min(), 1e-9), max(b.max() - b.min(), 1e-9)
        self.scale = min(self.w * (1 - 2 * pad) / bw, self.h * (1 - 2 * pad) / bh)
        return self

    def project(self, P, ss: int = 1) -> np.ndarray:
        """世界坐标 → (屏幕 x, 屏幕 y, 深度)，深度越小离相机越近。"""
        q = np.asarray(P, dtype=float)
        a = (q @ self.right - self.mid[0]) * self.scale * ss + self.w * ss / 2
        b = self.h * ss / 2 - (q @ self.up - self.mid[1]) * self.scale * ss
        return np.stack([a, b, q @ self.fwd], axis=-1)


def render(items, cam: Camera, ss: int = 3, bg=(0.94, 0.93, 0.91)):
    """items: [{"P", "N", "T", "color", "metallic"}]。返回 (超采样图像, Z 缓冲)。"""
    W, H = cam.w * ss, cam.h * ss
    zbuf = np.full((H, W), np.inf)
    img = np.empty((H, W, 3), dtype=np.float64)
    img[:] = bg
    light = _unit(-0.45 * cam.right + 0.65 * cam.up + 0.60 * cam.to_cam)
    half = _unit(light + cam.to_cam)
    for it in items:
        S = cam.project(it["P"], ss)
        N = np.asarray(it["N"], dtype=float)
        base = np.asarray(it["color"], dtype=float)
        metal = float(it.get("metallic", 0.35))
        for a, b, c in it["T"]:
            x0, y0, z0 = S[a]
            x1, y1, z1 = S[b]
            x2, y2, z2 = S[c]
            area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
            if area >= -1e-9:
                continue  # 背面（屏幕 y 向下，所以正面三角形的有向面积为负）
            xmin, xmax = max(int(math.floor(min(x0, x1, x2))), 0), min(int(math.ceil(max(x0, x1, x2))), W - 1)
            ymin, ymax = max(int(math.floor(min(y0, y1, y2))), 0), min(int(math.ceil(max(y0, y1, y2))), H - 1)
            if xmin > xmax or ymin > ymax:
                continue
            X, Y = np.meshgrid(np.arange(xmin, xmax + 1) + 0.5, np.arange(ymin, ymax + 1) + 0.5)
            w0 = ((x1 - X) * (y2 - Y) - (x2 - X) * (y1 - Y)) / area
            w1 = ((x2 - X) * (y0 - Y) - (x0 - X) * (y2 - Y)) / area
            w2 = 1.0 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any():
                continue
            z = w0 * z0 + w1 * z1 + w2 * z2
            zs = zbuf[ymin:ymax + 1, xmin:xmax + 1]
            m = inside & (z < zs)
            if not m.any():
                continue
            n = w0[m][:, None] * N[a] + w1[m][:, None] * N[b] + w2[m][:, None] * N[c]
            n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
            diff = np.clip(n @ light, 0.0, 1.0)
            spec = np.clip(n @ half, 0.0, 1.0) ** 40.0
            amb = 0.34 + 0.14 * (n @ cam.up)
            col = base[None, :] * (amb + 0.72 * diff)[:, None] + spec[:, None] * (0.25 + 0.5 * metal)
            zs[m] = z[m]
            sub = img[ymin:ymax + 1, xmin:xmax + 1]
            sub[m] = np.clip(col, 0.0, 1.0)
    return img, zbuf


def to_image(img, ss: int) -> Image.Image:
    im = Image.fromarray((np.clip(img, 0.0, 1.0) * 255 + 0.5).astype(np.uint8))
    return im.resize((im.width // ss, im.height // ss), Image.LANCZOS) if ss > 1 else im


def draw_segments(img, zbuf, cam: Camera, segs, color, ss: int = 3, alpha: float = 1.0,
                  width: int = 2, occlude: bool = True, bias: float = 1.5e-4) -> None:
    """画三维线段；occlude=True 时被已有表面挡住的线段不画。"""
    H, W = zbuf.shape
    col = np.asarray(color, dtype=float)
    for p0, p1 in segs:
        s0, s1 = cam.project(np.array([p0, p1]), ss)
        n = max(int(math.hypot(s1[0] - s0[0], s1[1] - s0[1]) * 2), 2)
        t = np.linspace(0.0, 1.0, n)[:, None]
        pts = s0[None, :] * (1 - t) + s1[None, :] * t
        ix, iy = np.floor(pts[:, 0]).astype(int), np.floor(pts[:, 1]).astype(int)
        ok = (ix >= 0) & (ix < W - width) & (iy >= 0) & (iy < H - width)
        if occlude:
            ok &= pts[:, 2] <= zbuf[iy.clip(0, H - 1), ix.clip(0, W - 1)] + bias
        for dx in range(width):
            for dy in range(width):
                yy, xx = iy[ok] + dy, ix[ok] + dx
                img[yy, xx] = img[yy, xx] * (1 - alpha) + col * alpha


def crease_segments(P, T, angle_deg: float = 28.0):
    """相邻面夹角超过阈值的棱（硬边），用于在预览里勾出轮廓。"""
    _, inv = np.unique(np.round(P / 1e-7).astype(np.int64), axis=0, return_inverse=True)
    inv = inv.reshape(-1)
    v0 = P[T[:, 0]]
    fn = np.cross(P[T[:, 1]] - v0, P[T[:, 2]] - v0)
    fn /= np.linalg.norm(fn, axis=1, keepdims=True)
    edges: dict[tuple[int, int], list] = {}
    for ti, (a, b, c) in enumerate(T):
        for u, v in ((a, b), (b, c), (c, a)):
            edges.setdefault((min(inv[u], inv[v]), max(inv[u], inv[v])), []).append((ti, u, v))
    limit = math.cos(math.radians(angle_deg))
    return [(P[e[0][1]], P[e[0][2]]) for e in edges.values()
            if len(e) == 2 and float(fn[e[0][0]] @ fn[e[1][0]]) < limit]


def box_edges(center, half):
    c, h = np.asarray(center, dtype=float), np.asarray(half, dtype=float)
    corners = [c + h * np.array([sx, sy, sz]) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    return [(corners[i], corners[j]) for i in range(8) for j in range(i + 1, 8)
            if np.count_nonzero(corners[i] != corners[j]) == 1]


def font(size: int):
    for name in ("msyh.ttc", "simhei.ttf", "simsun.ttc", "segoeui.ttf"):
        p = Path("C:/Windows/Fonts") / name
        if p.exists():
            return ImageFont.truetype(str(p), size)
    return ImageFont.load_default()
