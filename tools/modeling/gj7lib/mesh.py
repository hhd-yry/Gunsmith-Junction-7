"""网格构建器。所有几何以毫米书写，落盘时换算为米。

每个顶点带位置、法线、UV（先写"岛内坐标"，由 uv.pack_islands 统一排进 0–1）。
每个岛独占一组顶点，所以硬边和 UV 接缝天然断开。
"""
from __future__ import annotations

import math

import numpy as np

MM = 0.001


class Mesh:
    def __init__(self) -> None:
        self.pos: list[tuple[float, float, float]] = []
        self.nrm: list[tuple[float, float, float]] = []
        self.uv: list[tuple[float, float]] = []
        self.tris: list[tuple[int, int, int]] = []
        self.islands: list[list[int]] = []
        self._island: list[int] = []

    # ── 顶点 / 面 ────────────────────────────────────────────
    def vertex(self, p, n, uv) -> int:
        self.pos.append((p[0] * MM, p[1] * MM, p[2] * MM))
        self.nrm.append((float(n[0]), float(n[1]), float(n[2])))
        self.uv.append((float(uv[0]), float(uv[1])))
        self._island.append(len(self.pos) - 1)
        return len(self.pos) - 1

    def end_island(self) -> None:
        if self._island:
            self.islands.append(self._island)
            self._island = []

    def tri(self, a: int, b: int, c: int) -> None:
        """加一个三角形。绕序按顶点法线自动校正，保证几何法线与着色法线同向。"""
        pa, pb, pc = (np.array(self.pos[i]) for i in (a, b, c))
        g = np.cross(pb - pa, pc - pa)
        ref = np.array(self.nrm[a]) + np.array(self.nrm[b]) + np.array(self.nrm[c])
        if float(g @ ref) < 0.0:
            b, c = c, b
        self.tris.append((a, b, c))

    # ── 收尾 ────────────────────────────────────────────────
    def recenter(self) -> np.ndarray:
        """把包围盒中心移到原点，返回移动量（毫米）。"""
        P = np.array(self.pos)
        c = (P.min(axis=0) + P.max(axis=0)) / 2
        self.pos = [tuple(p - c) for p in P]
        return c / MM

    def size_mm(self) -> np.ndarray:
        P = np.array(self.pos)
        return (P.max(axis=0) - P.min(axis=0)) / MM

    def arrays(self):
        return (
            np.array(self.pos, dtype=np.float64),
            np.array(self.nrm, dtype=np.float64),
            np.array(self.tris, dtype=np.int64),
        )


def add_lathe(mesh: Mesh, profile, segments: int = 20) -> None:
    """绕 X 轴的回转体。

    profile: [(x, r), ...]，单位毫米。走向约定：从后端轴心出发 → 沿外表面向前 →
    到前端面 → 进入孔内 → 回到轴心。按这个走向，每一段的法线都指向实体之外。

    每一段是一个独立 UV 岛：侧壁 / 锥面展开成矩形，端面和台阶面保持环形。
    """
    for k in range(len(profile) - 1):
        x0, r0 = profile[k]
        x1, r1 = profile[k + 1]
        dx, dr = x1 - x0, r1 - r0
        length = math.hypot(dx, dr)
        if length < 1e-9:
            continue
        nx, nr = -dr / length, dx / length
        # 接缝放在正下方（-Y），且让顶点落在 ±Y / ±Z 轴上，包围盒才正好是 2r
        ang = [-math.pi / 2 + 2 * math.pi * j / segments for j in range(segments + 1)]
        cs = [math.cos(a) for a in ang]
        sn = [math.sin(a) for a in ang]

        if r0 < 1e-9 or r1 < 1e-9:
            # 圆盘：三角扇
            r = max(r0, r1)
            xc = x0 if r0 < 1e-9 else x1
            c = mesh.vertex((xc, 0.0, 0.0), (nx, 0.0, 0.0), (r, r))
            ring = [
                mesh.vertex((xc, r * cs[j], r * sn[j]), (nx, 0.0, 0.0),
                            (r + r * cs[j], r + r * sn[j]))
                for j in range(segments)
            ]
            for j in range(segments):
                mesh.tri(c, ring[j], ring[(j + 1) % segments])
        elif abs(dx) < 1e-9:
            # 垂直于轴线的环面（台阶面、端面）
            ro = max(r0, r1)
            a = [mesh.vertex((x0, r0 * cs[j], r0 * sn[j]), (nx, nr * cs[j], nr * sn[j]),
                             (ro + r0 * cs[j], ro + r0 * sn[j])) for j in range(segments)]
            b = [mesh.vertex((x1, r1 * cs[j], r1 * sn[j]), (nx, nr * cs[j], nr * sn[j]),
                             (ro + r1 * cs[j], ro + r1 * sn[j])) for j in range(segments)]
            for j in range(segments):
                mesh.tri(a[j], a[(j + 1) % segments], b[(j + 1) % segments])
                mesh.tri(a[j], b[(j + 1) % segments], b[j])
        else:
            # 侧壁 / 锥面：展开成矩形，宽 = 平均周长，高 = 母线长
            width = 2 * math.pi * (r0 + r1) / 2
            a = [mesh.vertex((x0, r0 * cs[j], r0 * sn[j]), (nx, nr * cs[j], nr * sn[j]),
                             (width * j / segments, 0.0)) for j in range(segments + 1)]
            b = [mesh.vertex((x1, r1 * cs[j], r1 * sn[j]), (nx, nr * cs[j], nr * sn[j]),
                             (width * j / segments, length)) for j in range(segments + 1)]
            for j in range(segments):
                mesh.tri(a[j], a[j + 1], b[j + 1])
                mesh.tri(a[j], b[j + 1], b[j])
        mesh.end_island()
