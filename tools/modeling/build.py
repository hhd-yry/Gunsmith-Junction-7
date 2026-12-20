#!/usr/bin/env python3
"""生成手枪部件 .glb，自检并渲染预览图。

用法（任意目录）：
    python build.py                # 全部已实现的部件
    python build.py grip magazine  # 指定部件
    python build.py --sync         # 全部通过后同步至游戏资源目录

输出：
    delivery/<id>.glb
    tools/modeling/preview/<id>_preview.png    三视图 + 尺寸标注
    tools/modeling/preview/assembly_context.png  已实现部件装进 9 个槽位后的样子

所有形体都按装配坐标（毫米，+X 枪口 / +Y 上 / +Z 右侧）设计，再把包围盒中心移到原点。
"""
from __future__ import annotations

import argparse
import math
import shutil
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from gj7lib import glb, render
from gj7lib.mesh import MM, Mesh, add_lathe, ring_sequence
from gj7lib.specs import SLOTS
from gj7lib.uv import pack_islands

ROOT = Path(__file__).resolve().parents[2]
DELIVERY = ROOT / "delivery"
PREVIEW = Path(__file__).resolve().parent / "preview"

BG = (0.94, 0.93, 0.91)
INK = (52, 50, 48)
RULE = (200, 196, 190)


# ── 部件 ────────────────────────────────────────────────────

def build_barrel() -> Mesh:
    """枪管：圆柱 + 膛口端加粗台阶 + 膛孔。包围盒 105 × 18 × 18 mm。"""
    m = Mesh()
    x0, x1 = -52.5, 52.5
    add_lathe(m, [
        (x0, 0.0),          # 后端面中心
        (x0, 7.2),          # 后端面
        (x0 + 0.8, 8.0),    # 后端倒角
        (-30.0, 8.0),       # 弹膛段
        (-29.0, 7.0),       # 过渡台阶
        (39.0, 7.0),        # 枪管主体
        (39.0, 8.6),        # 膛口台阶面
        (40.0, 9.0),        # 台阶倒角
        (x1 - 0.8, 9.0),    # 膛口加粗段
        (x1, 8.3),          # 膛口倒角
        (x1, 4.5),          # 膛口端面
        (x1 - 8.0, 4.5),    # 膛孔内壁
        (x1 - 8.0, 0.0),    # 膛孔底
    ], segments=20)
    return m


SLIDE_GROOVES = (-22.0, -16.0, -10.0, -4.0, 2.0)   # 侧面防滑纹：每条 3 mm 宽、1 mm 深
SLIDE_SLOT = (-56.0, -26.0)                        # 拉机柄槽：30 × 6 mm，深 2 mm
SLIDE_REAR_SIGHT = (-65.0, -57.0)
SLIDE_FRONT_SIGHT = (104.5, 112.0)


def slide_section(x: float) -> list[tuple[float, float, float]]:
    """套筒在 x 处的横截面，16 个点：从右下角起，沿右侧向上，越过顶面，再沿左侧向下。"""
    zs = 13.0 if any(g <= x <= g + 3.0 for g in SLIDE_GROOVES) else 14.0
    zslot = 12.0 if SLIDE_SLOT[0] <= x <= SLIDE_SLOT[1] else zs
    top, floor = 52.5, 51.0                       # 顶面、瞄具凹槽底
    if SLIDE_REAR_SIGHT[0] <= x <= SLIDE_REAR_SIGHT[1]:
        top, floor = 55.0, 53.5                   # 照门：凸起 2.5 mm，中间留缺口
    if SLIDE_FRONT_SIGHT[0] <= x <= SLIDE_FRONT_SIGHT[1]:
        floor = 55.0                              # 准星：凹槽底升到顶
    scale = 1.0
    if x > 113.5:                                 # 前端圆角：俯视呈椭圆收窄
        scale = math.sqrt(max(1.0 - ((x - 113.5) / 14.8) ** 2, 0.0))
        floor = top
    if x > 125.5:                                 # 前端上缘倒角
        top -= x - 125.5
        floor = top
    inset = 1.0 if x <= -67.5 else 0.0            # 后端倒角
    right = [
        (14.0, 25.0 + inset), (zs, 28.0), (zslot, 31.0), (zslot, 37.0),
        (zs, 49.5), (11.0, top - inset), (4.0, top - inset), (3.5, floor - inset),
    ]
    right = [(z * scale - inset, y) for z, y in right]
    pts = right + [(-z, y) for z, y in reversed(right)]
    return [(x, y, z) for z, y in pts]


def build_slide() -> Mesh:
    """套筒：最长的件。顶部瞄具凹槽 + 照门 / 准星，侧面防滑纹，后端拉机柄槽，前端圆角。
    包围盒 195 × 30 × 28 mm。"""
    xs = [-67.5, -66.5, -65.0, -57.0, -56.0, -26.0, -25.0]
    for g in SLIDE_GROOVES:
        xs += [g - 0.4, g, g + 3.0, g + 3.4]
    xs += [103.0, 104.5, 112.0, 113.5, 115.0, 119.0, 122.5, 125.5, 127.5]
    m = Mesh()
    ring_sequence(m, [slide_section(x) for x in xs])
    return m


FRAME_SLOTS = ((24.0, 29.0), (38.0, 43.0), (52.0, 57.0))


def frame_section(x: float):
    """底部预留连续的中央边，供装饰环两端使用。"""
    groove = any(a <= x <= b for a, b in FRAME_SLOTS)
    base = -7 if groove else -9
    end = abs(x) >= 70
    side = 13 if x <= -34 else 10
    points = [
        (8, base + int(end)), (side, base + int(end)), (side, -4),
        (13, -1), (13, 20), (11, 23), (11, 25 - int(end)),
    ]
    if end:
        points = [(z - 1, y) for z, y in points]
    return [(x, y, z) for z, y in points + [(-z, y) for z, y in reversed(points)]]


def build_frame() -> Mesh:
    """一体低模轮廓。下方的 U 形饰环与主体共享边界，侧视能看透。"""
    xs = [-70, -68, -47, -34, -31, -24, 11, 18, 21]
    for a, b in FRAME_SLOTS:
        xs += [a - 0.5, a, b, b + 0.5]
    xs += [68, 70]
    m = Mesh()
    sections = [frame_section(x) for x in xs]
    bottom = len(sections[0]) - 1
    ring_sequence(m, sections, skip={(xs.index(x), bottom) for x in (-31, 11)})

    # 侧视轮廓的外边和内边。首尾两个截面与主体开口的四个角完全重合。
    path = [
        (-31, -9, -24, -9, 8),
        (-32, -16, -24, -16, 8),
        (-33, -30, -25, -30, 7),
        (-34, -40, -25, -38, 7),
        (-33, -45, -23, -41, 7),
        (-28, -48, -20, -43, 7),
        (-19, -48, -16, -43, 7),
        (3, -48, 1, -43, 7),
        (10, -46, 6, -41, 7),
        (15, -40, 9, -37, 7),
        (18, -28, 11, -27, 7),
        (18, -16, 11, -16, 8),
        (18, -9, 11, -9, 8),
    ]
    rings = [[(xo, yo, z), (xi, yi, z), (xi, yi, -z), (xo, yo, -z)]
             for xo, yo, xi, yi, z in path]
    ring_sequence(m, rings, cap_start=False, cap_end=False)
    return m


def build_trigger() -> Mesh:
    """月牙状的铜色游戏棋子，宽肩、折线收边和三道装饰纹。"""
    profile = [
        (-9, -18, -2, 5), (-10, -19, -1, 6), (-13, -19, -1, 6),
        (-15, -18, -3, 6), (-16, -17, -5, 5), (-18, -16, -7, 5),
        (-20, -16, -8, 5), (-21, -16.3, -8.7, 4.5), (-22, -16.5, -9, 5),
        (-24, -17, -10, 5), (-25, -17, -10.3, 4.5), (-26, -17, -10, 5),
        (-28, -17, -10, 5), (-29, -16.8, -10, 4.5), (-30, -16.5, -9, 5),
        (-33, -15, -8, 5), (-36, -13, -6, 5), (-39, -10, -4, 4),
        (-41, -7, -4, 3),
    ]
    rings = []
    for y, left, right, width in profile:
        edge = [(left, width - 1), (left + 1, width), (right - 1, width), (right, width - 1)]
        rings.append([(x, y, z) for x, z in edge + [(x, -z) for x, z in reversed(edge)]])
    mesh = Mesh()
    ring_sequence(mesh, rings)
    return mesh


GRIP_TOP, GRIP_BOTTOM = -9.0, -85.0              # 包围盒 Y 范围（34 × 76 × 28，中心 (-48, -47, 0)）
GRIP_WELL = (-55.0, -41.0, 9.5)                  # 弹匣井：X 范围、半宽（弹匣体 12 × 17，四周留 1 mm）
GRIP_WELL_TOP = -14.0                            # 井顶 Y：井深 64 mm，刚好容下弹匣体
GRIP_POCKET = (-61.25, 10.25, -78.75)            # 底板槽：后壁 X、两侧半宽、槽顶 Y（底板 26 × 20 × 6，四周留 0.25 mm）
GRIP_PANEL = (-78.0, -30.5)                      # 侧面防滑纹面板的 Y 范围
GRIP_GROOVES = (-32.0, -39.0, -46.0, -53.0, -60.0, -67.0, -74.0)   # 面板上的横槽：每条 3 mm 高


def grip_rear(y: float) -> float:
    """握把后缘：下段后倾约 10.2°，上段向前收成虎口弧线，顶端向后伸出。"""
    if y <= -35.0:
        return -65.0 + (y + 85.0) * 0.18
    if y <= -25.0:
        return -56.0 - (y + 35.0) * 0.1
    if y <= -17.5:
        return -57.0 - (y + 25.0) * 0.4
    if y <= -12.0:
        return -60.0 - (y + 17.5) * (5.0 / 5.5)
    return -65.0


def grip_front(y: float) -> float:
    """握把前缘：前倾约 5.6°。"""
    return -31.0 + (y - GRIP_TOP) * (7.5 / 76.0)


def grip_panel(y: float) -> float:
    """握把侧面防滑纹：面板下沉 0.8 mm，其中 7 条横槽再下沉 0.7 mm。返回该高度的半宽。"""
    if not (GRIP_PANEL[0] <= y <= GRIP_PANEL[1]):
        return 14.0
    if any(g - 3.0 <= y <= g for g in GRIP_GROOVES):
        return 12.5
    return 13.2


def grip_section(y: float) -> list[tuple[float, float, float]]:
    """握把在高度 y 处的水平截面，12 个点：从后缘右角起，沿右侧向前，再沿左侧向后。"""
    xr, xf, zp, c = grip_rear(y), grip_front(y), grip_panel(y), 4.0
    right = [(xr, 10.0), (xr + c, 14.0), (xr + c + 1.5, zp), (xf - c - 1.5, zp), (xf - c, 14.0), (xf, 10.0)]
    pts = right + [(x, -z) for x, z in reversed(right)]
    return [(x, y, z) for x, z in pts]


def grip_mouth(y: float) -> list[tuple[float, float, float]]:
    """底板槽在高度 y 处的轮廓，12 个点，与握把外轮廓一一对应：后壁、两侧壁，前端敞开。"""
    x0, hz = GRIP_POCKET[0], GRIP_POCKET[1]
    xf = grip_front(y)
    right = [(x0, 5.0), (x0, hz), (x0 + 3.0, hz), ((x0 + xf) / 2, hz), (xf - 0.6, hz), (xf, 10.0)]
    pts = right + [(x, -z) for x, z in reversed(right)]
    return [(x, y, z) for x, z in pts]


def grip_well_ring(y: float) -> list[tuple[float, float, float]]:
    """弹匣井在高度 y 处的轮廓，12 个点，与底板槽轮廓一一对应。"""
    x0, x1, hz = GRIP_WELL
    right = [(x0, 2.5), (x0, hz), (x0 + 2.5, hz), ((x0 + x1) / 2 + 1.0, hz), (x1, hz), (x1, 7.5)]
    pts = right + [(x, -z) for x, z in reversed(right)]
    return [(x, y, z) for x, z in pts]


def build_grip() -> Mesh:
    """握把：向下略后倾的板状，侧面有防滑纹，底部有弹匣井和底板槽。包围盒 34 × 76 × 28 mm。"""
    ys = [GRIP_TOP, -12.0, -17.5, -25.0, -30.0, GRIP_PANEL[1]]
    for g in GRIP_GROOVES:
        ys += [g + 0.3, g, g - 3.0, g - 3.3]
    ys += [GRIP_PANEL[0], GRIP_POCKET[2], GRIP_BOTTOM]
    rings = [grip_section(y) for y in ys]
    k = len(rings)
    rings += [
        grip_mouth(GRIP_BOTTOM),      # 底面：从外轮廓折进底板槽
        grip_mouth(GRIP_POCKET[2]),   # 槽壁向上到槽顶
        grip_well_ring(GRIP_POCKET[2]),  # 槽顶：折进弹匣井
        grip_well_ring(GRIP_WELL_TOP),   # 井壁向上 64 mm，再封顶
    ]
    m = Mesh()
    # 底板槽这一段的前壁要敞开（底板从这里伸出去）：外侧前脸（k-2 带）和槽的前壁（k 带）都不生成
    ring_sequence(m, rings, skip={(k - 2, 5), (k, 5)})
    return m


MAG_PLATE = (-61.0, -35.0, 10.0, -85.0, -79.0)   # 底板：X 范围、半宽、Y 范围
MAG_BODY = (-54.0, -42.0, 8.5, -79.0, -15.0)     # 匣体：X 范围、半宽、Y 范围
MAG_SLOT = (-52.0, -45.5, 4.0, -20.0)            # 顶部装弹口：X 范围、半宽、底面 Y


def mag_section(y: float, xr: float, xf: float, hz: float, ch: float) -> list[tuple[float, float, float]]:
    """弹匣在高度 y 处的水平截面，12 个点：后缘中点起，沿右侧向前，再沿左侧向后。四角倒角 ch。"""
    right = [(xr, 3.0), (xr, hz - ch), (xr + ch, hz), (xf - ch, hz), (xf, hz - ch), (xf, 3.0)]
    pts = right + [(x, -z) for x, z in reversed(right)]
    return [(x, y, z) for x, z in pts]


def mag_slot_ring(y: float) -> list[tuple[float, float, float]]:
    """顶部装弹口在高度 y 处的轮廓，12 个点，与匣体顶端截面一一对应。"""
    x0, x1, hz = MAG_SLOT[:3]
    right = [(x0, 1.0), (x0, hz), (x0 + 1.5, hz), ((x0 + x1) / 2 + 1.0, hz), (x1, hz), (x1, 1.0)]
    pts = right + [(x, -z) for x, z in reversed(right)]
    return [(x, y, z) for x, z in pts]


def build_magazine() -> Mesh:
    """弹匣：扁长方体 + 底板。底板嵌在握把底部的槽里，前端伸出 3.5 mm。包围盒 26 × 70 × 20 mm。"""
    px0, px1, phz, py0, py1 = MAG_PLATE
    bx0, bx1, bhz, by0, by1 = MAG_BODY
    rings = [
        mag_section(py0, px0 + 1, px1 - 1, phz - 1, 2.5),      # 底板底面（四周 1 mm 倒角）
        mag_section(py0 + 1, px0, px1, phz, 2.5),
        mag_section(py1 - 1, px0, px1, phz, 2.5),
        mag_section(py1, px0 + 1, px1 - 1, phz - 1, 2.5),      # 底板顶面
        mag_section(by0, bx0, bx1, bhz, 1.5),                  # 匣体
    ]
    for y in (-70.0, -56.0):                                   # 两道加强筋：凸出 0.5 mm，高 5 mm（自下而上）
        rings += [
            mag_section(y - 6.0, bx0, bx1, bhz, 1.5),
            mag_section(y - 5.5, bx0 - 0.5, bx1 + 0.5, bhz + 0.5, 1.5),
            mag_section(y - 0.5, bx0 - 0.5, bx1 + 0.5, bhz + 0.5, 1.5),
            mag_section(y, bx0, bx1, bhz, 1.5),
        ]
    rings += [
        mag_section(-22.0, bx0, bx1, bhz, 1.5),
        mag_section(by1, bx0 + 1, bx1 - 1, bhz - 0.5, 1.5),    # 顶端略收窄
        mag_slot_ring(by1),                                    # 顶面折进装弹口
        mag_slot_ring(MAG_SLOT[3]),                            # 口壁向下 5 mm，再封底
    ]
    m = Mesh()
    ring_sequence(m, rings)
    return m


SPRING_TURNS = 8.0          # 圈数
SPRING_COIL_R = 4.85        # 中心线半径（毫米）
SPRING_WIRE_R = 1.15        # 钢丝半径（毫米）
SPRING_RINGS_PER_TURN = 8   # 每圈采样环数
SPRING_SIDES = 6            # 截面边数
SPRING_SPAN = 75.8          # 中心线在 X 方向的跨度


def build_recoil_spring() -> Mesh:
    """复进簧：螺旋弹簧。包围盒 78 × 12 × 12 mm。

    沿螺旋中心线放样一根圆截面的钢丝。截面坐标系取「径向 × 切向」，保证每环都垂直于中心线。
    """
    m = Mesh()
    steps = int(round(SPRING_TURNS * SPRING_RINGS_PER_TURN))
    rings = []
    for i in range(steps + 1):
        frac = i / steps
        ang = 2 * math.pi * SPRING_TURNS * frac
        c, s = math.cos(ang), math.sin(ang)
        x = -SPRING_SPAN / 2 + SPRING_SPAN * frac
        centre = np.array([x, SPRING_COIL_R * c, SPRING_COIL_R * s])

        # 中心线切向：d/dt (x, R cos, R sin)
        dx = SPRING_SPAN / steps
        dtheta = 2 * math.pi * SPRING_TURNS / steps
        tangent = np.array([dx, -SPRING_COIL_R * s * dtheta, SPRING_COIL_R * c * dtheta])
        tangent /= np.linalg.norm(tangent)

        radial = np.array([0.0, c, s])          # 与切向正交
        normal = np.cross(tangent, radial)
        normal /= np.linalg.norm(normal)

        ring = []
        for j in range(SPRING_SIDES):
            phi = 2 * math.pi * j / SPRING_SIDES
            p = centre + SPRING_WIRE_R * (math.cos(phi) * radial + math.sin(phi) * normal)
            ring.append((float(p[0]), float(p[1]), float(p[2])))
        rings.append(ring)

    ring_sequence(m, rings)
    return m


def build_firing_pin() -> Mesh:
    """击针：细长杆 + 尾部法兰 + 前端尖。包围盒 48 × 8 × 8 mm。"""
    m = Mesh()
    add_lathe(m, [
        (-24.0, 0.0),      # 尾端轴心
        (-24.0, 3.6),      # 尾端面
        (-23.2, 4.0),      # 尾端倒角
        (-19.0, 4.0),      # 法兰外圆
        (-19.0, 2.3),      # 法兰前端面
        (-17.2, 2.3),
        (-15.5, 1.75),     # 收成杆身
        (14.0, 1.75),      # 杆身
        (21.0, 1.1),       # 锥形过渡
        (23.0, 0.85),      # 针尖段
        (24.0, 0.85),      # 前端面
        (24.0, 0.0),       # 前端轴心
    ], segments=20)
    return m


def extractor_section(x: float) -> list[tuple[float, float, float]]:
    """抽壳钩在 x 处的截面（YZ 平面的 8 点倒角矩形）。

    尾座最厚、中段收窄、前端抬起成钩。x 在过渡处用密集采样做出台阶。
    """
    if x <= -6.0:                          # 尾座：枢轴部分
        y0, y1, hz, c = -5.0, 4.0, 3.0, 0.8
    elif x <= -4.8:                        # 台阶收窄
        t = (x + 6.0) / 1.2
        y0, y1, hz, c = -5.0 + 2.5 * t, 4.0 - 1.5 * t, 3.0 - 1.0 * t, 0.8
    elif x <= 2.0:                         # 中段
        y0, y1, hz, c = -2.5, 2.5, 2.0, 0.5
    elif x <= 3.2:                         # 前钩抬起
        t = (x - 2.0) / 1.2
        y0, y1, hz, c = -2.5, 2.5 + 2.5 * t, 2.0, 0.5
    else:                                  # 前钩
        y0, y1, hz, c = -2.5, 5.0, 2.0, 0.5
    pts = [
        (y0 + c, -hz), (y1 - c, -hz), (y1, -hz + c), (y1, hz - c),
        (y1 - c, hz), (y0 + c, hz), (y0, hz - c), (y0, -hz + c),
    ]
    return [(x, y, z) for y, z in pts]


def build_extractor() -> Mesh:
    """抽壳钩：尾座 + 中段 + 前端抬起的钩。包围盒 20 × 10 × 6 mm。"""
    xs = [-10.0, -9.4, -8.2, -7.0, -6.4, -6.0, -5.4, -4.8, -4.0,
          -2.6, -1.2, 0.2, 1.4, 2.0, 2.6, 3.2, 4.0, 5.2, 6.6,
          8.0, 9.2, 9.8, 10.0]
    m = Mesh()
    ring_sequence(m, [extractor_section(x) for x in xs])
    return m


PARTS = {"barrel": build_barrel, "slide": build_slide, "frame": build_frame, "grip": build_grip,
         "trigger": build_trigger,
         "magazine": build_magazine, "recoil_spring": build_recoil_spring,
         "firing_pin": build_firing_pin, "extractor": build_extractor}

# 特征探针：(说明, 起点, 方向, 取哪个轴的坐标, 设计值)，坐标为装配坐标毫米
PROBES = {
    "slide": [
        ("拉机柄槽底（深 2 mm）", (-41, 34, 100), (0, 0, -1), 2, 12.0),
        ("拉机柄槽以外侧面", (-60, 34, 100), (0, 0, -1), 2, 14.0),
        ("防滑纹槽底（深 1 mm）", (-20.5, 40, 100), (0, 0, -1), 2, 13.0),
        ("防滑纹之间的棱", (-17.5, 40, 100), (0, 0, -1), 2, 14.0),
        ("瞄具凹槽底", (0, 100, 0), (0, -1, 0), 1, 51.0),
        ("顶面", (0, 100, 8), (0, -1, 0), 1, 52.5),
        ("照门缺口", (-61, 100, 0), (0, -1, 0), 1, 53.5),
        ("照门顶", (-61, 100, 6), (0, -1, 0), 1, 55.0),
        ("准星顶", (108, 100, 0), (0, -1, 0), 1, 55.0),
        ("前端面", (200, 40, 0), (-1, 0, 0), 0, 127.5),
        ("底面", (0, -100, 0), (0, 1, 0), 1, 25.0),
    ],
    "frame": [
        ("主体上缘", (-58, 100, 0), (0, -1, 0), 1, 25.0),
        ("主体下缘", (0, -25, 0), (0, 1, 0), 1, -9.0),
        ("饰环内缘", (0, -25, 0), (0, -1, 0), 1, -43.0),
        ("饰环外缘", (0, -100, 0), (0, 1, 0), 1, -48.0),
    ],
    "trigger": [
        ("月牙上缘", (-10, 100, 0), (0, -1, 0), 1, -9.0),
        ("月牙下缘", (-6, -100, 0), (0, 1, 0), 1, -41.0),
    ],
    "grip": [
        ("弹匣井顶（井深 64 mm）", (-48, -200, 0), (0, 1, 0), 1, GRIP_WELL_TOP),
        ("底板槽顶", (-58, -200, 0), (0, 1, 0), 1, GRIP_POCKET[2]),
        ("底面（后壁）", (-63, -200, 0), (0, 1, 0), 1, GRIP_BOTTOM),
        ("底面（侧壁）", (-50, -200, 12), (0, 1, 0), 1, GRIP_BOTTOM),
        ("防滑纹面板", (-45, -37, 100), (0, 0, -1), 2, 13.2),
        ("防滑纹横槽", (-45, -33.5, 100), (0, 0, -1), 2, 12.5),
        ("面板以外侧面", (-45, -80, 100), (0, 0, -1), 2, 14.0),
        ("前缘（下段）", (100, -70, 0), (-1, 0, 0), 0, grip_front(-70.0)),
        ("后缘（下段）", (-200, -80, 0), (1, 0, 0), 0, grip_rear(-80.0)),
        ("后缘（虎口最窄处）", (-200, -35, 0), (1, 0, 0), 0, -56.0),
        ("后缘（虎口弧线）", (-200, -17.5, 0), (1, 0, 0), 0, -60.0),
        ("后缘（顶端）", (-200, -10, 0), (1, 0, 0), 0, -65.0),
        ("顶面", (-48, 100, 0), (0, -1, 0), 1, GRIP_TOP),
    ],
    "magazine": [
        ("底板底面", (-48, -200, 0), (0, 1, 0), 1, MAG_PLATE[3]),
        ("底板顶面（前端伸出部分）", (-36.5, 100, 0), (0, -1, 0), 1, MAG_PLATE[4]),
        ("匣体侧面", (-48, -40, 100), (0, 0, -1), 2, MAG_BODY[2]),
        ("加强筋", (-48, -73, 100), (0, 0, -1), 2, MAG_BODY[2] + 0.5),
        ("前缘", (100, -40, 0), (-1, 0, 0), 0, MAG_BODY[1]),
        ("顶部装弹口底", (-48, 100, 0), (0, -1, 0), 1, MAG_SLOT[3]),
        ("顶面", (-48, 100, 6), (0, -1, 0), 1, MAG_BODY[4]),
    ],
    "recoil_spring": [],
    "firing_pin": [
        ("针尖端面", (100, 0, 0), (-1, 0, 0), 0, 24.0),
        ("尾端面", (-100, 0, 0), (1, 0, 0), 0, -24.0),
        ("法兰外圆", (-21, 100, 0), (0, -1, 0), 1, 4.0),
        ("杆身直径", (0, 100, 0), (0, -1, 0), 1, 1.75),
        ("针尖直径", (23, 100, 0), (0, -1, 0), 1, 0.85),
    ],
    "extractor": [
        ("尾座顶面", (-8, 100, 0), (0, -1, 0), 1, 4.0),
        ("中段顶面", (0, 100, 0), (0, -1, 0), 1, 2.5),
        ("前钩顶面", (8, 100, 0), (0, -1, 0), 1, 5.0),
        ("底面", (0, -100, 0), (0, 1, 0), 1, -2.5),
        ("前端面", (100, 0, 0), (-1, 0, 0), 0, 10.0),
        ("后端面", (-100, 0, 0), (1, 0, 0), 0, -10.0),
        ("尾座侧面", (-8, 0, 100), (0, 0, -1), 2, 3.0),
    ],
}

# 预览图第三个面板的视角
THIRD = {
    "barrel": ("front", "枪口端视（从 +X 看）"),
    "slide": ("top", "俯视（从 +Y 看）"),
    "trigger": ("front", "正视（从 +X 看）"),
    "frame": ("front", "前端视（从 +X 看）"),
    "grip": ("bottom", "仰视（从 −Y 看，底板槽开口）"),
    "magazine": ("front", "前端视（从 +X 看）"),
    "recoil_spring": ("front", "端视（从 +X 看，看螺旋圈）"),
    "firing_pin": ("front", "端视（从 +X 看，看针尖）"),
    "extractor": ("top", "俯视（从 +Y 看，看钩形）"),
}


# ── 生成与自检 ──────────────────────────────────────────────

def build_part(part: str):
    """生成一个部件，返回 (网格, 包围盒中心在装配坐标中的位置[毫米])。"""
    mesh = PARTS[part]()
    center = mesh.recenter()
    if any(n is None for n in mesh.nrm):
        mesh.finalize_normals()  # 回转体已带显式法线，不需要重算，保持文件逐字节不变
    pack_islands(mesh)
    return mesh, center


def probe(d, center, origin, direction, axis) -> float | None:
    """从装配坐标（毫米）发射线，返回命中点在该轴上的装配坐标（毫米）。"""
    o = (np.asarray(origin, dtype=float) - center) * MM
    hit = glb.first_hit(d["P"], d["T"], o, direction)
    return None if hit is None else float((o[axis] + hit[0] * direction[axis]) / MM + center[axis])


def build_and_check(part: str):
    _sid, _label, size, _off, color = next(s for s in SLOTS if s[0] == part)
    mesh, center = build_part(part)
    P, N, T = mesh.arrays()
    out = DELIVERY / f"{part}.glb"
    glb.write_glb(out, part, P, N, np.array(mesh.uv), T, color)
    print(f"\n== {part} ==\n写出 {out.relative_to(ROOT)}（{out.stat().st_size} 字节，{len(P)} 顶点，{len(T)} 三角面）")

    rows = glb.check_glb(out, size)
    d = glb.read_glb(out)
    if part == "barrel":
        hit = glb.first_hit(d["P"], d["T"], (1.0, 0.0, 0.0), (-1.0, 0.0, 0.0))
        x_hit = (1.0 - hit[0]) / MM if hit else float("nan")
        rows.append((abs(x_hit - 44.5) < 0.01, "朝向：膛口在 +X",
                     f"沿轴线从 +X 射入，首个命中点 x = {x_hit:.2f} mm（膛孔底在 44.50 mm）"))
    for label, origin, direction, axis, expect in PROBES.get(part, []):
        got = probe(d, center, origin, direction, axis)
        rows.append((got is not None and abs(got - expect) < 0.05, f"特征：{label}",
                     "未命中" if got is None else f"实测 {got:.2f} mm，设计 {expect:.2f} mm"))

    failed = 0
    for ok, name, detail in rows:
        print(f"  [{'通过' if ok else '失败'}] {name}：{detail}")
        failed += not ok
    print(f"  自检：{'全部通过' if not failed else f'{failed} 项未通过'}")
    return (P, N, T), color, size, failed


# ── 预览图 ──────────────────────────────────────────────────

def _camera(view: str, w: int, h: int) -> render.Camera:
    if view == "top":
        return render.Camera(0, 90, w, h, up=(0, 0, -1))
    if view == "bottom":
        return render.Camera(0, -90, w, h, up=(0, 0, 1))
    if view == "front":
        return render.Camera(90, 0, w, h)
    return render.Camera(0, 0, w, h)


def _panel(P, N, T, color, cam: render.Camera, ss: int = 3) -> Image.Image:
    img, zbuf = render.render([{"P": P, "N": N, "T": T, "color": color}], cam, ss=ss, bg=BG)
    render.draw_segments(img, zbuf, cam, render.crease_segments(P, T), (0.10, 0.10, 0.12), ss=ss, alpha=0.55)
    return render.to_image(img, ss)


def preview(part: str, P, N, T, color, size, vlabel: str) -> Path:
    W, H = 1800, 920
    canvas = Image.new("RGB", (W, H), tuple(int(c * 255) for c in BG))
    draw = ImageDraw.Draw(canvas)
    f_title, f_dim = render.font(26), render.font(24)

    # A：3/4 视图
    cam = render.Camera(52, 22, W, 500).fit(P, pad=0.07)
    canvas.paste(_panel(P, N, T, color, cam), (0, 0))
    draw.text((24, 18), "3/4 视图", fill=INK, font=f_title)

    # B：侧视（从 +Z 看，枪口朝右）+ 尺寸标注
    pw, ph, oy = 1150, 420, 500
    cam = render.Camera(0, 0, pw, ph).fit(P, pad=0.2)
    canvas.paste(_panel(P, N, T, color, cam), (0, oy))
    draw.text((24, oy + 18), "侧视（从 +Z 看，枪口朝右）", fill=INK, font=f_title)
    mn, mx = P.min(axis=0), P.max(axis=0)
    a = cam.project([[mn[0], mn[1], 0.0]])[0]
    b = cam.project([[mx[0], mx[1], 0.0]])[0]
    y = oy + a[1] + 34
    draw.line([(a[0], y), (b[0], y)], fill=INK, width=2)
    for x in (a[0], b[0]):
        draw.line([(x, y - 9), (x, y + 9)], fill=INK, width=2)
        draw.line([(x, oy + a[1] + 8), (x, y - 9)], fill=RULE, width=1)
    label = f"{size[0]:.0f} mm"
    draw.text(((a[0] + b[0]) / 2 - draw.textlength(label, font=f_dim) / 2, y + 10), label, fill=INK, font=f_dim)
    x = b[0] + 34
    draw.line([(x, oy + a[1]), (x, oy + b[1])], fill=INK, width=2)
    for yy in (oy + a[1], oy + b[1]):
        draw.line([(x - 9, yy), (x + 9, yy)], fill=INK, width=2)
    draw.text((x + 14, oy + (a[1] + b[1]) / 2 - 17), vlabel, fill=INK, font=f_dim)

    # C：第三个视角
    view, title = THIRD[part]
    cam = _camera(view, W - pw, ph).fit(P, pad=0.14)
    canvas.paste(_panel(P, N, T, color, cam), (pw, oy))
    draw.text((pw + 24, oy + 18), title, fill=INK, font=f_title)

    draw.line([(0, oy), (W, oy)], fill=RULE, width=1)
    draw.line([(pw, oy), (pw, H)], fill=RULE, width=1)
    out = PREVIEW / f"{part}_preview.png"
    canvas.save(out)
    return out


def context(solids: dict) -> Path:
    """已实现的部件画成实体，其余槽位画成占位包围盒。solids: {id: (P, N, T)}，坐标为部件局部坐标。"""
    W, H = 1600, 900
    items, corners = [], []
    for sid, _label, size, off, col in SLOTS:
        c, h = np.array(off) * MM, np.array(size) * MM / 2
        if sid in solids:
            P, N, T = solids[sid]
            items.append({"P": P + c, "N": N, "T": T, "color": col})
            corners += [P.min(axis=0) + c, P.max(axis=0) + c]
        else:
            corners += [c + h * np.array([sx, sy, sz]) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    vertices = [it["P"] for it in items] + [np.array(corners)]
    # 为左下图例和标题留白，按所有顶点投影取景，避免斜视时切掉模型。
    cam = render.Camera(22, 12, W, H).fit(np.concatenate(vertices), pad=0.12)
    cam.mid[0] -= W * 0.10 / cam.scale
    img, zbuf = render.render(items, cam, ss=3, bg=BG)
    for sid, _label, size, off, col in SLOTS:
        c, h = np.array(off) * MM, np.array(size) * MM / 2
        if sid in solids:
            P, _N, T = solids[sid]
            render.draw_segments(img, zbuf, cam, render.crease_segments(P + c, T), (0.10, 0.10, 0.12), ss=3, alpha=0.55)
        else:
            render.draw_segments(img, zbuf, cam, render.box_edges(c, h), col, ss=3, alpha=0.9)
    im = render.to_image(img, 3)
    draw = ImageDraw.Draw(im, "RGBA")
    f = render.font(24)
    draw.text((24, 18), f"旧七号道岔   /   装配预览    {len(solids)} / {len(SLOTS)}", fill=INK, font=render.font(26))
    x0, y0, row = 24, H - 24 - 9 * 34 - 16, 34
    draw.rectangle([x0 - 10, y0 - 10, x0 + 330, H - 16], fill=(255, 255, 255, 215), outline=RULE + (255,))
    for i, (sid, label, _size, _off, col) in enumerate(SLOTS):
        y = y0 + i * row
        rgb = tuple(int(v * 255) for v in col)
        box = [x0, y + 4, x0 + 20, y + 24]
        if sid in solids:
            draw.rectangle(box, fill=rgb + (255,), outline=INK + (255,))
        else:
            draw.rectangle(box, outline=rgb + (255,), width=2)
        draw.text((x0 + 32, y), f"{label}（{'实体' if sid in solids else '占位包围盒'}）", fill=INK, font=f)
    out = PREVIEW / "assembly_context.png"
    im.save(out)
    return out


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # Windows 控制台默认是 GBK
    parser = argparse.ArgumentParser(description="生成并自检低模游戏美术")
    parser.add_argument("--sync", action="store_true", help="自检通过后同步模型至游戏目录")
    parser.add_argument("parts", nargs="*", help="指定部件，默认生成全部")
    args = parser.parse_args()
    names = args.parts or list(PARTS)
    unknown = [n for n in names if n not in PARTS]
    if unknown:
        print(f"未知部件：{', '.join(unknown)}。已实现：{', '.join(PARTS)}")
        return 2

    DELIVERY.mkdir(parents=True, exist_ok=True)
    PREVIEW.mkdir(parents=True, exist_ok=True)
    solids, failed = {}, 0
    for part in names:
        (P, N, T), color, size, bad = build_and_check(part)
        failed += bad
        solids[part] = (P, N, T)
        vlabel = f"直径 {size[1]:.0f} mm" if part == "barrel" else f"{size[1]:.0f} mm"
        print("预览图：" + str(preview(part, P, N, T, color, size, vlabel).relative_to(ROOT)))
    for part in PARTS:  # 装配图要画全部已实现的部件，不只是这次生成的
        if part not in solids:
            mesh, _center = build_part(part)
            solids[part] = mesh.arrays()
    print("装配图：" + str(context(solids).relative_to(ROOT)))
    print(f"\n自检结果：{'全部通过' if not failed else f'{failed} 项未通过'}")
    if args.sync and not failed:
        dest = ROOT / "game/art/models"
        dest.mkdir(parents=True, exist_ok=True)
        for name in names:
            source = DELIVERY / f"{name}.glb"
            target = dest / source.name
            if not target.is_file() or source.read_bytes() != target.read_bytes():
                shutil.copyfile(source, target)
        print(f"已同步 {len(names)} 件至 {dest}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
