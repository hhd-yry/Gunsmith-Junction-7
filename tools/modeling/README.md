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
python build.py barrel
```

| 输出 | 说明 |
|---|---|
| `delivery/barrel.glb` | 部件模型 |
| `tools/modeling/preview/barrel_preview.png` | 三视图 + 尺寸标注 |
| `tools/modeling/preview/barrel_context.png` | 装进 9 个槽位后的样子，其余为占位包围盒 |

命令同时按需求书第 8 节的验收清单打印自检结果；有未通过项时退出码为 1。

## 目录

| 文件 | 作用 |
|---|---|
| `build.py` | 入口：生成 → 导出 → 自检 → 出预览图 |
| `gj7lib/specs.py` | 9 个槽位的包围盒、中心偏移、颜色；面数范围和尺寸容差 |
| `gj7lib/mesh.py` | 网格构建器；`add_lathe` 生成绕 X 轴的回转体 |
| `gj7lib/uv.py` | 把 UV 岛排进 0–1，互不重叠 |
| `gj7lib/glb.py` | GLB 写出、读回、自检 |
| `gj7lib/render.py` | 预览图用的软件光栅器（正交相机 + Z 缓冲） |

## 约定

- 坐标：+X 枪口、+Y 上、+Z 枪身右侧。代码里用毫米书写，落盘换算成米。
- 原点在包围盒中心，由 `Mesh.recenter()` 居中。
- 尺寸不靠缩放凑数：形体直接按包围盒设计，自检量出实际尺寸后与 `specs.py` 比对（容差 5%）。
- 预览图只供人眼检查；是否合格以 `glb.check_glb()` 的结果为准。

## 新增一个部件

1. 在 `build.py` 里加 `build_<id>()`，返回 `Mesh`。目前只有 `add_lathe`（回转体），其他形体要自己加。
2. 在 `main()` 里登记这个 id，并补上对应的朝向检查。
3. 运行 `python build.py <id>`，确认自检全部通过。

## 当前进度

- 已实现：`barrel`（试样，440 三角面）。
- 未实现：其余 8 件。需求书第 6 节要求试样通过前不做后面的。
