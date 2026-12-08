#!/usr/bin/env python3
"""交付件独立校验器。

不复用 tools/modeling 的任何代码，直接解析 .glb 二进制，
按 docs/MODELING-BRIEF.md 的硬约束逐项核对。

用法：
    python tools/validate_delivery.py            # 校验 delivery/ 下所有已交付文件
    python tools/validate_delivery.py barrel     # 只校验指定件
"""

import json
import struct
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DELIVERY = ROOT / "delivery"

# 来自 docs/MODELING-BRIEF.md 第 2 节，必须与 game/scenes/main.gd 的 _pistol_slots() 一致
SPEC = {
    "grip":          {"cn": "握把",     "size": (34, 76, 28),   "offset": (-48, -47, 0)},
    "frame":         {"cn": "套筒座",   "size": (140, 32, 26),  "offset": (0, 0, 0)},
    "trigger":       {"cn": "扳机组",   "size": (26, 26, 14),   "offset": (-8, -30, 0)},
    "barrel":        {"cn": "枪管",     "size": (105, 18, 18),  "offset": (50, 20, 0)},
    "recoil_spring": {"cn": "复进簧",   "size": (78, 12, 12),   "offset": (48, 2, 0)},
    "slide":         {"cn": "套筒",     "size": (195, 30, 28),  "offset": (30, 40, 0)},
    "firing_pin":    {"cn": "击针",     "size": (48, 8, 8),     "offset": (-40, 40, 0)},
    "extractor":     {"cn": "抽壳钩",   "size": (20, 10, 6),    "offset": (110, 40, 12)},
    "magazine":      {"cn": "弹匣",     "size": (26, 70, 20),   "offset": (-48, -50, 0)},
}

SIZE_TOLERANCE = 0.05      # 尺寸误差上限 5%
CENTER_TOLERANCE_MM = 3.0  # 原点离包围盒中心不超过 3mm
TRI_MIN, TRI_MAX = 300, 1500

GLB_MAGIC = b"glTF"
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942


# ── GLB 解析 ────────────────────────────────────────────────

def read_glb(path: Path):
    data = path.read_bytes()
    if len(data) < 12:
        raise ValueError("文件太小，不是 GLB")
    magic, version, total = struct.unpack_from("<4sII", data, 0)
    if magic != GLB_MAGIC:
        raise ValueError("魔数不是 glTF")
    if version != 2:
        raise ValueError(f"glTF 版本 {version}，需要 2")

    gltf, binary = None, None
    offset = 12
    while offset + 8 <= total:
        chunk_len, chunk_type = struct.unpack_from("<II", data, offset)
        offset += 8
        chunk = data[offset:offset + chunk_len]
        offset += chunk_len
        if chunk_type == CHUNK_JSON:
            gltf = json.loads(chunk.decode("utf-8"))
        elif chunk_type == CHUNK_BIN:
            binary = chunk

    if gltf is None:
        raise ValueError("缺少 JSON 块")
    return gltf, binary


def node_matrix(node: dict) -> np.ndarray:
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T

    t = np.array(node.get("translation", [0, 0, 0]), dtype=np.float64)
    x, y, z, w = node.get("rotation", [0, 0, 0, 1])
    s = np.array(node.get("scale", [1, 1, 1]), dtype=np.float64)

    rot = np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w),     2 * (x * z + y * w)],
        [2 * (x * y + z * w),     1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w),     2 * (y * z + x * w),     1 - 2 * (x * x + y * y)],
    ])

    m = np.eye(4)
    m[:3, :3] = rot @ np.diag(s)
    m[:3, 3] = t
    return m


def collect_meshes(gltf: dict):
    """返回 [(mesh_index, world_matrix)]"""
    out = []
    scenes = gltf.get("scenes", [])
    roots = []
    if scenes:
        roots = scenes[gltf.get("scene", 0)].get("nodes", [])
    elif "nodes" in gltf:
        roots = list(range(len(gltf["nodes"])))

    def walk(index: int, parent: np.ndarray):
        node = gltf["nodes"][index]
        world = parent @ node_matrix(node)
        if "mesh" in node:
            out.append((node["mesh"], world))
        for child in node.get("children", []):
            walk(child, world)

    for r in roots:
        walk(r, np.eye(4))
    return out


def accessor_minmax(gltf: dict, accessor_index: int):
    acc = gltf["accessors"][accessor_index]
    if "min" not in acc or "max" not in acc:
        raise ValueError("POSITION 访问器缺少 min/max，无法校验包围盒")
    return np.array(acc["min"], dtype=np.float64), np.array(acc["max"], dtype=np.float64)


def measure(path: Path) -> dict:
    gltf, _ = read_glb(path)

    lo = np.full(3, np.inf)
    hi = np.full(3, -np.inf)
    triangles = 0
    has_normal = True
    has_uv = True
    primitives = 0

    for mesh_index, world in collect_meshes(gltf):
        mesh = gltf["meshes"][mesh_index]
        for prim in mesh.get("primitives", []):
            primitives += 1
            attrs = prim.get("attributes", {})
            if "POSITION" not in attrs:
                raise ValueError("图元缺少 POSITION")
            has_normal = has_normal and ("NORMAL" in attrs)
            has_uv = has_uv and ("TEXCOORD_0" in attrs)

            a_lo, a_hi = accessor_minmax(gltf, attrs["POSITION"])

            # 八个角点变换到世界坐标
            for cx in (a_lo[0], a_hi[0]):
                for cy in (a_lo[1], a_hi[1]):
                    for cz in (a_lo[2], a_hi[2]):
                        p = world @ np.array([cx, cy, cz, 1.0])
                        lo = np.minimum(lo, p[:3])
                        hi = np.maximum(hi, p[:3])

            if "indices" in prim:
                triangles += gltf["accessors"][prim["indices"]]["count"] // 3
            else:
                triangles += gltf["accessors"][attrs["POSITION"]]["count"] // 3

    return {
        "lo": lo,
        "hi": hi,
        "size_mm": (hi - lo) * 1000.0,
        "center_mm": ((hi + lo) / 2.0) * 1000.0,
        "triangles": triangles,
        "primitives": primitives,
        "materials": len(gltf.get("materials", [])),
        "meshes": len(gltf.get("meshes", [])),
        "nodes": len(gltf.get("nodes", [])),
        "has_normal": has_normal,
        "has_uv": has_uv,
    }


# ── 校验 ────────────────────────────────────────────────────

def check(part_id: str, info: dict) -> list:
    problems = []
    spec = SPEC[part_id]

    # 1. 尺寸（逐轴比对，能抓出 X/Y 写反）
    expected = np.array(spec["size"], dtype=np.float64)
    actual = info["size_mm"]
    for axis, name in enumerate("XYZ"):
        if expected[axis] <= 0:
            continue
        delta = abs(actual[axis] - expected[axis]) / expected[axis]
        if delta > SIZE_TOLERANCE:
            problems.append(
                f"{name} 轴尺寸 {actual[axis]:.1f}mm，"
                f"要求 {expected[axis]:.0f}mm（偏差 {delta*100:.1f}%）"
            )

    # 2. 原点必须在包围盒中心
    center = info["center_mm"]
    if np.max(np.abs(center)) > CENTER_TOLERANCE_MM:
        problems.append(
            f"原点偏离包围盒中心 {center.round(1)} mm，要求三轴都在 ±{CENTER_TOLERANCE_MM}mm 内"
        )

    # 3. 面数
    tris = info["triangles"]
    if not (TRI_MIN <= tris <= TRI_MAX):
        problems.append(f"三角面 {tris}，要求 {TRI_MIN}–{TRI_MAX}")

    # 4. 结构
    if info["meshes"] != 1:
        problems.append(f"网格对象 {info['meshes']} 个，要求 1 个")
    if info["primitives"] != 1:
        problems.append(f"图元 {info['primitives']} 个，要求 1 个")
    if info["materials"] != 1:
        problems.append(f"材质槽 {info['materials']} 个，要求 1 个")

    # 5. 属性
    if not info["has_normal"]:
        problems.append("缺少 NORMAL（法线）")
    if not info["has_uv"]:
        problems.append("缺少 TEXCOORD_0（UV）")

    return problems


def main(argv: list) -> int:
    targets = argv[1:] if len(argv) > 1 else sorted(SPEC.keys())
    delivered, missing, failed = [], [], []

    print(f"校验目录：{DELIVERY}\n")
    print(f"{'部件':<14}{'尺寸 X×Y×Z (mm)':<26}{'原点偏移 (mm)':<22}{'面数':<8}{'结论'}")
    print("-" * 96)

    for part_id in targets:
        path = DELIVERY / f"{part_id}.glb"
        if not path.exists():
            missing.append(part_id)
            continue

        try:
            info = measure(path)
        except Exception as exc:  # noqa: BLE001
            failed.append(part_id)
            print(f"{part_id:<14}解析失败：{exc}")
            continue

        problems = check(part_id, info)
        cn = SPEC[part_id]["cn"]
        size = info["size_mm"]
        center = info["center_mm"]
        size_text = f"{size[0]:.0f}×{size[1]:.0f}×{size[2]:.0f}"
        center_text = f"({center[0]:+.1f}, {center[1]:+.1f}, {center[2]:+.1f})"
        verdict = "通过" if not problems else "不通过"

        print(f"{part_id:<14}{size_text:<26}{center_text:<22}{info['triangles']:<8}{verdict}")
        for p in problems:
            print(f"    - {cn}：{p}")

        if problems:
            failed.append(part_id)
        else:
            delivered.append(part_id)

    # 装配后整体比例
    passed = [p for p in targets if p in delivered]
    if passed:
        print("\n装配后整体包围盒：")
        lo = np.full(3, np.inf)
        hi = np.full(3, -np.inf)
        for part_id in passed:
            info = measure(DELIVERY / f"{part_id}.glb")
            offset = np.array(SPEC[part_id]["offset"], dtype=np.float64)
            lo = np.minimum(lo, info["lo"] * 1000.0 + offset)
            hi = np.maximum(hi, info["hi"] * 1000.0 + offset)
        total = hi - lo
        print(f"  已装部件合计：{total[0]:.0f} × {total[1]:.0f} × {total[2]:.0f} mm")
        print(f"  参考：Glock 17 约 186 × 132 × 33 mm")

    print("\n" + "=" * 96)
    print(f"通过 {len(delivered)} 件：{', '.join(delivered) if delivered else '无'}")
    if failed:
        print(f"不通过 {len(failed)} 件：{', '.join(failed)}")
    if missing:
        print(f"未交付 {len(missing)} 件：{', '.join(missing)}")

    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
