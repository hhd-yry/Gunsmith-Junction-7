# 程序化建模工具

用代码生成 `docs/MODELING-BRIEF.md` 里的手枪部件 `.glb`，不依赖 Blender。
几何体、UV、法线都由 Python 生成；导出后重新读回文件做自检，并渲染预览图。

## 环境

- Python 3.12（只在 3.12 上测试过）
- numpy
- Pillow

## 用法

在 `tools/modeling` 目录下：

```
python build.py                # 全部已实现的部件
python build.py barrel slide   # 只生成指定部件
```

| 输出 | 说明 |
|---|---|
| `delivery/<id>.glb` | 部件模型 |
| `tools/modeling/preview/<id>_preview.png` | 三视图 + 尺寸标注 |
| `tools/modeling/preview/assembly_context.png` | 已实现部件装进 9 个槽位后的样子，其余为占位包围盒 |

命令对每个部件按需求书第 8 节的验收清单逐项自检，并用射线探针核对特征位置；有未通过项时退出码为 1。

## 目录

| 文件 | 作用 |
|---|---|
| `build.py` | 入口：生成 → 导出 → 自检 → 出预览图；9 个部件的形体定义也在其中 |
| `gj7lib/specs.py` | 9 个槽位的包围盒、中心偏移、颜色；面数范围和尺寸容差 |
| `gj7lib/mesh.py` | 网格构建器；`add_lathe` 回转体、`ring_sequence` 沿一串闭合环放样 |
| `gj7lib/uv.py` | 把 UV 岛排进 0–1，互不重叠 |
| `gj7lib/glb.py` | GLB 写出、读回、自检 |
| `gj7lib/render.py` | 预览图用的软件光栅器（正交相机 + Z 缓冲） |

## 约定

- 坐标：+X 枪口、+Y 上、+Z 枪身右侧。形体按装配坐标用毫米书写，落盘换算成米。
- 原点在包围盒中心，由 `Mesh.recenter()` 居中。
- 尺寸不靠缩放凑数：形体直接按包围盒设计，自检量出实际尺寸后与 `specs.py` 比对（容差 5%）。
- 每个部件是一个封闭流形，没有内部面，也不靠多个零件互相穿插拼出来。
- 预览图只供人眼检查；是否合格以 `glb.check_glb()` 的结果为准。

### 握把的倾角

需求书写握把"约 20°"，但包围盒只有 34 mm 宽，里面还要容下 26 mm 宽的弹匣，
20° 倾角下握把只剩 3–4 mm 厚。实际做法是后缘下段后倾约 8.6°、前缘约 4.4°，
上段后缘向前收成虎口弧线；弹匣井按竖直的弹匣留出。

## 新增一个部件

1. 在 `build.py` 里加 `build_<id>()`，返回 `Mesh`。现有两种形体：`add_lathe`（绕 X 轴的回转体）、
   `ring_sequence`（给一串点数相同的闭合环，自动连面、封口、算硬边 / 平滑法线）。
2. 在 `PARTS` 里登记，并在 `PROBES` 里写上要核对的特征（射线起点、方向、设计值）。
3. 运行 `python build.py <id>`，确认自检全部通过。

## 当前进度

| 部件 | 状态 | 三角面 |
|---|---|---|
| `barrel` 枪管 | 试样，已通过 | 440 |
| `slide` 套筒 | 第一批 | 1152 |
| `frame` 套筒座 | 第一批 | 400 |
| `grip` 握把 | 第一批 | 936 |
| `trigger` 扳机组 | 未实现 | |
| `recoil_spring` 复进簧 | 未实现 | |
| `firing_pin` 击针 | 未实现 | |
| `extractor` 抽壳钩 | 未实现 | |
| `magazine` 弹匣 | 未实现 | |
