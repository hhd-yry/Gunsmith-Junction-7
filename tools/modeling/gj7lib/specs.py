"""游戏和美术工具共用布局。GLB 采用包围盒中心作为原点。"""
import json
from pathlib import Path


LAYOUT_PATH = Path(__file__).resolve().parents[3] / "game/data/parts/pistol_layout.json"
LAYOUT = json.loads(LAYOUT_PATH.read_text(encoding="utf-8"))
# 用于模型和预览图的显示名称与颜色。
ART = {
    "grip": ("握把", (0.31, 0.26, 0.19)),
    "frame": ("套筒座", (0.39, 0.39, 0.41)),
    "trigger": ("扳机组", (0.74, 0.47, 0.22)),
    "barrel": ("枪管", (0.56, 0.56, 0.59)),
    "recoil_spring": ("复进簧", (0.74, 0.60, 0.26)),
    "slide": ("套筒", (0.30, 0.33, 0.36)),
    "firing_pin": ("击针", (0.78, 0.78, 0.81)),
    "extractor": ("抽壳钩", (0.62, 0.44, 0.26)),
    "magazine": ("弹匣", (0.24, 0.31, 0.24)),
}
if LAYOUT.keys() != ART.keys():
    raise ValueError(f"{LAYOUT_PATH} 中的部件 ID 与美术清单不一致")

SLOTS = [
    (sid, ART[sid][0], tuple(slot["size_mm"]), tuple(slot["offset_mm"]), ART[sid][1])
    for sid, slot in LAYOUT.items()
]

TRI_MIN = 300
TRI_MAX = 1500
SIZE_TOLERANCE = 0.05  # 包围盒尺寸允许误差
