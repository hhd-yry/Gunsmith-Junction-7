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
        self.nrm: list[tuple[float, float, float] | None] = []
        self.uv: list[tuple[float, float]] = []
        self.tris: list[tuple[int, int, int]] = []
        self.islands: list[list[int]] = []
        self._island: list[int] = []
        self._shell_start = 0

    # ── 顶点 / 面 ────────────────────────────────────────────
    def vertex(self, p, uv, n=None) -> int:
        """加一个顶点。n 为 None 时由 finalize_normals 按相邻面自动计算。"""
        self.pos.append((p[0] * MM, p[1] * MM, p[2] * MM))
        self.nrm.append(None if n is None else (float(n[0]), float(n[1]), float(n[2])))
        self.uv.append((float(uv[0]), float(uv[1])))
        self._island.append(len(self.pos) - 1)
        return len(self.pos) - 1

    def end_island(self) -> None:
        if self._island:
            self.islands.append(self._island)
            self._island = []

    def tri(self, a: int, b: int, c: int) -> None:
        """加一个三角形，绕序由调用方保证。"""
        self.tris.append((a, b, c))

    def tri_facing(self, a: int, b: int, c: int) -> None:
        """加一个三角形，绕序按顶点的显式法线校正（几何法线与着色法线同向）。"""
        pa, pb, pc = (np.array(self.pos[i]) for i in (a, b, c))
        g = np.cross(pb - pa, pc - pa)
        ref = np.array(self.nrm[a]) + np.array(self.nrm[b]) + np.array(self.nrm[c])
        if float(g @ ref) < 0.0:
            b, c = c, b
        self.tris.append((a, b, c))

    def begin_shell(self) -> None:
        self._shell_start = len(self.tris)

    def end_shell(self) -> None:
        """把自 begin_shell 起加入的三角形统一成朝外：封闭壳的有向体积为负就整体翻转。"""
        P = np.array(self.pos)
        tris = self.tris[self._shell_start:]
        vol = sum(float(np.dot(P[a], np.cross(P[b], P[c]))) for a, b, c in tris)
        if vol < 0.0:
            self.tris[self._shell_start:] = [(a, c, b) for a, b, c in tris]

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

    def finalize_normals(self, crease_deg: float = 20.0) -> None:
        """补齐缺失的法线并拆分出最终顶点表。

        相邻面夹角小于 crease_deg 时共享一个平滑法线，否则各自保留面法线（硬边）。
        显式给出法线的顶点（add_lathe）保持不变。最后把位置、法线、UV 都相同的角合并。
        """
        P = np.array(self.pos)
        T = np.array(self.tris)
        _, inv = np.unique(np.round(P / 1e-7).astype(np.int64), axis=0, return_inverse=True)
        inv = inv.reshape(-1)
        v0 = P[T[:, 0]]
        fn = np.cross(P[T[:, 1]] - v0, P[T[:, 2]] - v0)
        fu = fn / np.maximum(np.linalg.norm(fn, axis=1, keepdims=True), 1e-30)

        parent = list(range(len(T)))

        def find(x: int) -> int:
            while parent[x] != x:
                parent[x] = parent[parent[x]]
                x = parent[x]
            return x

        edges: dict[tuple[int, int], list[int]] = {}
        for t, (a, b, c) in enumerate(T):
            for u, v in ((a, b), (b, c), (c, a)):
                wu, wv = int(inv[u]), int(inv[v])
                edges.setdefault((min(wu, wv), max(wu, wv)), []).append(t)
        limit = math.cos(math.radians(crease_deg))
        for fs in edges.values():
            if len(fs) == 2 and float(fu[fs[0]] @ fu[fs[1]]) >= limit:
                ra, rb = find(fs[0]), find(fs[1])
                if ra != rb:
                    parent[ra] = rb

        groups: dict[tuple[int, int], list[int]] = {}
        for t, (a, b, c) in enumerate(T):
            for i in (a, b, c):
                groups.setdefault((int(inv[i]), find(t)), []).append(t)
        gnorm = {}
        for k, fs in groups.items():
            n = fn[fs].sum(axis=0)
            gnorm[k] = n / max(float(np.linalg.norm(n)), 1e-30)

        island_of = np.zeros(len(self.pos), dtype=int)
        for k, idx in enumerate(self.islands):
            island_of[idx] = k

        remap: dict = {}
        pos, nrm, uv, isl, tris = [], [], [], [], []
        for t, (a, b, c) in enumerate(T):
            tri = []
            for i in (a, b, c):
                n = self.nrm[i]
                if n is None:
                    n = tuple(float(x) for x in gnorm[(int(inv[i]), find(t))])
                key = (int(inv[i]), tuple(np.round(n, 4)), tuple(np.round(self.uv[i], 6)))
                j = remap.get(key)
                if j is None:
                    j = remap[key] = len(pos)
                    pos.append(self.pos[i])
                    nrm.append(n)
                    uv.append(self.uv[i])
                    isl.append(int(island_of[i]))
                tri.append(j)
            tris.append(tuple(tri))
        self.pos, self.nrm, self.uv, self.tris = pos, nrm, uv, tris
        self.islands = [[] for _ in range(len(self.islands))]
        for j, k in enumerate(isl):
            self.islands[k].append(j)


# ── 形体 ────────────────────────────────────────────────────

def add_lathe(mesh: Mesh, profile, segments: int = 20) -> None:
    """绕 X 轴的回转体，法线显式给出。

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
            c = mesh.vertex((xc, 0.0, 0.0), (r, r), (nx, 0.0, 0.0))
            ring = [
                mesh.vertex((xc, r * cs[j], r * sn[j]), (r + r * cs[j], r + r * sn[j]), (nx, 0.0, 0.0))
                for j in range(segments)
            ]
            for j in range(segments):
                mesh.tri_facing(c, ring[j], ring[(j + 1) % segments])
        elif abs(dx) < 1e-9:
            # 垂直于轴线的环面（台阶面、端面）
            ro = max(r0, r1)
            a = [mesh.vertex((x0, r0 * cs[j], r0 * sn[j]), (ro + r0 * cs[j], ro + r0 * sn[j]),
                             (nx, nr * cs[j], nr * sn[j])) for j in range(segments)]
            b = [mesh.vertex((x1, r1 * cs[j], r1 * sn[j]), (ro + r1 * cs[j], ro + r1 * sn[j]),
                             (nx, nr * cs[j], nr * sn[j])) for j in range(segments)]
            for j in range(segments):
                mesh.tri_facing(a[j], a[(j + 1) % segments], b[(j + 1) % segments])
                mesh.tri_facing(a[j], b[(j + 1) % segments], b[j])
        else:
            # 侧壁 / 锥面：展开成矩形，宽 = 平均周长，高 = 母线长
            width = 2 * math.pi * (r0 + r1) / 2
            a = [mesh.vertex((x0, r0 * cs[j], r0 * sn[j]), (width * j / segments, 0.0),
                             (nx, nr * cs[j], nr * sn[j])) for j in range(segments + 1)]
            b = [mesh.vertex((x1, r1 * cs[j], r1 * sn[j]), (width * j / segments, length),
                             (nx, nr * cs[j], nr * sn[j])) for j in range(segments + 1)]
            for j in range(segments):
                mesh.tri_facing(a[j], a[j + 1], b[j + 1])
                mesh.tri_facing(a[j], b[j + 1], b[j])
        mesh.end_island()


def _area(a, b, c) -> float:
    """三角形面积（平方毫米）。"""
    a, b, c = (np.asarray(p, dtype=float) for p in (a, b, c))
    return 0.5 * float(np.linalg.norm(np.cross(b - a, c - a)))


_EPS = 1e-9  # 面积小于此值（平方毫米）的三角形视为退化，不生成


def _cap(mesh: Mesh, ring, reverse: bool) -> None:
    """用三角扇封住一个环（要求环相对质心是星形的）。UV 岛是环的真实形状。"""
    R = np.array(ring, dtype=float)
    c = R.mean(axis=0)
    nrm = np.zeros(3)
    for j in range(len(R)):
        nrm += np.cross(R[j] - c, R[(j + 1) % len(R)] - c)
    nrm /= np.linalg.norm(nrm)
    e1 = R[0] - c
    e1 /= np.linalg.norm(e1)
    e2 = np.cross(nrm, e1)
    cv = mesh.vertex(c, (0.0, 0.0))
    vs = [mesh.vertex(p, (float((p - c) @ e1), float((p - c) @ e2))) for p in R]
    for j in range(len(R)):
        j1 = (j + 1) % len(R)
        if _area(c, R[j], R[j1]) <= _EPS:
            continue
        if reverse:
            mesh.tri(cv, vs[j1], vs[j])
        else:
            mesh.tri(cv, vs[j], vs[j1])
    mesh.end_island()


def ring_sequence(mesh: Mesh, rings, cap_start: bool = True, cap_end: bool = True, skip=()) -> None:
    """沿一串闭合环放样：相邻两环之间连四边形，首尾可选封口。

    rings: [[(x, y, z), ...], ...]，每环点数相同、走向一致，单位毫米。
    整段侧面是一个矩形 UV 岛；每个封口是独立的 UV 岛。环可以折返（例如外壳 → 底面 → 内孔），
    只要相邻两环的点一一对应、不交叉即可。

    skip: [(环间序号, 边序号), ...]，这些四边形不生成（例如开一个口子）。
    面积为零的三角形（相邻两环有重合的点）自动跳过。
    """
    R = np.array(rings, dtype=float)
    n = R.shape[1]
    seg = np.linalg.norm(np.roll(R, -1, axis=1) - R, axis=2)            # (K, n) 每条边长
    cum = np.concatenate([np.zeros((len(R), 1)), np.cumsum(seg, axis=1)], axis=1)
    per = cum[:, -1:]
    u = cum / per * float(per.mean())                                  # 每环按自身弧长占满岛宽
    dist = np.linalg.norm(R[1:] - R[:-1], axis=2).mean(axis=1)
    v = np.concatenate([[0.0], np.cumsum(dist)])

    idx = np.zeros((len(R), n + 1), dtype=int)
    for k in range(len(R)):
        for j in range(n + 1):
            idx[k, j] = mesh.vertex(R[k, j % n], (u[k, j], v[k]))
    skip = set(skip)
    mesh.begin_shell()
    for k in range(len(R) - 1):
        for j in range(n):
            if (k, j) in skip:
                continue
            j1 = (j + 1) % n
            a, b, c, d = idx[k, j], idx[k, j + 1], idx[k + 1, j + 1], idx[k + 1, j]
            if _area(R[k, j], R[k, j1], R[k + 1, j1]) > _EPS:
                mesh.tri(a, b, c)
            if _area(R[k, j], R[k + 1, j1], R[k + 1, j]) > _EPS:
                mesh.tri(a, c, d)
    mesh.end_island()
    if cap_start:
        _cap(mesh, R[0], reverse=True)
    if cap_end:
        _cap(mesh, R[-1], reverse=False)
    mesh.end_shell()
