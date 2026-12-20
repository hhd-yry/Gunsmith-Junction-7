#!/usr/bin/env python3
"""交付件独立校验器。

不复用 tools/modeling 的任何代码，直接解析 .glb 二进制，
读取共享布局后，独立测量 GLB 内的三角网格。

用法：
    python tools/validate_delivery.py            # 校验 delivery/ 下所有已交付文件
    python tools/validate_delivery.py --strict   # 完整交付及引擎目录一致性
    python tools/validate_delivery.py barrel     # 只校验指定件
"""

import argparse
import json
import struct
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DELIVERY = ROOT / "delivery"

GAME_MODELS = ROOT / "game/art/models"
LAYOUT = ROOT / "game/data/parts/pistol_layout.json"
PART_NAMES = {
    "grip": "握把", "frame": "套筒座", "trigger": "扳机组", "barrel": "枪管",
    "recoil_spring": "复进簧", "slide": "套筒", "firing_pin": "击针",
    "extractor": "抽壳钩", "magazine": "弹匣",
}


def load_spec() -> dict:
    slots = json.loads(LAYOUT.read_text(encoding="utf-8"))
    if set(slots) != set(PART_NAMES):
        raise ValueError(f"部件 ID 不匹配：{sorted(set(PART_NAMES) ^ set(slots))}")
    result = {}
    for sid, item in slots.items():
        size = np.asarray(item["size_mm"], dtype=float)
        offset = np.asarray(item["offset_mm"], dtype=float)
        if (size.shape != (3,) or offset.shape != (3,) or not np.isfinite(size).all()
                or not np.isfinite(offset).all() or (size <= 0).any()):
            raise ValueError(f"{sid} 的布局参数非法")
        result[sid] = {"cn": PART_NAMES[sid], "size": size, "offset": offset}
    return result


SPEC = load_spec()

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

    if total != len(data):
        raise ValueError("GLB 长度与文件不一致")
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

    if gltf is None or binary is None:
        raise ValueError("缺少 JSON 或 BIN 块")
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


def vertex_positions(gltf: dict, binary: bytes, index: int) -> np.ndarray:
    """读取实际顶点。仅支持当前美术管线使用的非稀疏 float32 VEC3。"""
    acc = gltf["accessors"][index]
    if acc["type"] != "VEC3" or acc["componentType"] != 5126 or "sparse" in acc:
        raise ValueError("不支持的 POSITION 格式")
    view = gltf["bufferViews"][acc["bufferView"]]
    start = view.get("byteOffset", 0)
    offset = acc.get("byteOffset", 0)
    stride = view.get("byteStride", 12)
    count = acc["count"]
    if (view["buffer"] != 0 or start < 0 or offset < 0 or count < 1 or stride < 12
            or offset + stride * (count - 1) + 12 > view["byteLength"]
            or start + view["byteLength"] > len(binary)):
        raise ValueError("POSITION 数据范围非法")
    points = np.ndarray((count, 3), dtype="<f4", buffer=binary,
                        offset=start + offset, strides=(stride, 4))
    if not np.isfinite(points).all():
        raise ValueError("顶点包含非有限数值")
    return points


def measure(path: Path) -> dict:
    gltf, binary = read_glb(path)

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

            if prim.get("mode", 4) != 4:
                raise ValueError("需要三角形图元")
            positions = vertex_positions(gltf, binary, attrs["POSITION"])
            points = positions @ world[:3, :3].T + world[:3, 3]
            if not np.isfinite(points).all():
                raise ValueError("变换产生非有限数值")
            lo = np.minimum(lo, points.min(axis=0))
            hi = np.maximum(hi, points.max(axis=0))
            count = gltf["accessors"][prim.get("indices", attrs["POSITION"])]["count"]
            if count % 3:
                raise ValueError("三角形索引数量非法")
            triangles += count // 3

    if primitives == 0:
        raise ValueError("无网格图元")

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
    parser = argparse.ArgumentParser(description="检查游戏 GLB 交付件")
    parser.add_argument("--strict", action="store_true", help="检查完整清单及游戏资源副本")
    parser.add_argument("parts", nargs="*", help="只检查指定部件")
    args = parser.parse_args(argv[1:])
    if args.strict and args.parts:
        parser.error("--strict 要求检查完整清单，不接受指定部件")
    targets = args.parts or sorted(SPEC)
    if not set(targets) <= set(SPEC):
        parser.error(f"未知部件：{sorted(set(targets) - set(SPEC))}")
    measured = {}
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
        measured[part_id] = info
        if args.strict:
            runtime = GAME_MODELS / path.name
            if not runtime.is_file() or runtime.read_bytes() != path.read_bytes():
                problems.append(f"游戏目录缺少或未同步 {path.name}")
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
            info = measured[part_id]
            offset = np.array(SPEC[part_id]["offset"], dtype=np.float64)
            lo = np.minimum(lo, info["lo"] * 1000.0 + offset)
            hi = np.maximum(hi, info["hi"] * 1000.0 + offset)
        total = hi - lo
        print(f"  已装部件合计：{total[0]:.0f} × {total[1]:.0f} × {total[2]:.0f} mm")
        print(f"  总计 {sum(measured[p]['triangles'] for p in passed)} 个三角面")
    if args.strict and len(delivered) == len(SPEC):
        # 检查整体上缘是否出现透光缝，底端两层装饰是否对齐。
        for a, b, face in (("frame", "slide", "hi"), ("grip", "magazine", "lo")):
            y1 = measured[a][face][1] * 1000 + SPEC[a]["offset"][1]
            y2 = measured[b]["lo"][1] * 1000 + SPEC[b]["offset"][1]
            if abs(y1 - y2) > 0.05:
                print(f"轮廓错位：{a} 与 {b}")
                failed.append(f"{a}/{b}")

    print("\n" + "=" * 96)
    print(f"通过 {len(delivered)} 件：{', '.join(delivered) if delivered else '无'}")
    if failed:
        print(f"不通过 {len(failed)} 件：{', '.join(failed)}")
    if missing:
        print(f"未交付 {len(missing)} 件：{', '.join(missing)}")

    return int(bool(failed or (missing and (args.strict or args.parts))))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
