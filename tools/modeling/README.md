# 旧七号道岔 · 低模美术工具

游戏里的九个部件都有独立的 GLB。整体效果见[装配预览](preview/assembly_context.png)。这张图由软件渲染器生成，实际光照与材质请在 Godot 中确认。

## 生成和校验

在仓库根目录运行。使用 Python 3.12 或 3.13，依赖 NumPy 与 Pillow。

```sh
python -X utf8 tools/modeling/build.py frame trigger
python -X utf8 tools/validate_delivery.py frame trigger
```

生成器默认只写入 `delivery/` 和 `tools/modeling/preview/`。省略部件名会生成全部九件。加上 `--sync` 后，本次指定的部件全部自检通过才会复制到 `game/art/models/`。修改过的游戏模型需要 Godot 重新导入。

```sh
python -X utf8 tools/modeling/build.py --sync
python -X utf8 tools/validate_delivery.py --strict
```

严格模式用于发布前检查。它要求九件齐全，校验布局与模型的匹配度、关键轮廓的对齐情况，并逐字节比对交付目录和游戏目录。失败返回非零退出码。开发期间可不加参数检查已经交付的文件。显式指定部件时，缺件也算失败。

## 布局和预览

- [pistol_layout.json](../../game/data/parts/pistol_layout.json) 是游戏和美术工具共用的布局清单。每个 ID 对应 `size_mm` 和 `offset_mm` 三维向量，允许小数。所有 GLB 使用包围盒中心作为局部原点，写出时转换为米。历史设计稿中的布局仅供回顾。
- [gj7lib/specs.py](gj7lib/specs.py) 读取清单并补上中文名与调色板。[build.py](build.py) 负责各部件造型、轮廓探针和预览。合成图由当前生成器计算，已发布资产请另用严格模式校验。
- [gj7lib/glb.py](gj7lib/glb.py) 从写出的文件读回网格，检查法线、流形、UV、尺寸和面数等。[validate_delivery.py](../validate_delivery.py) 独立解析 GLB 中的实际顶点并应用节点变换。
- 新的套筒座底部包含一体式装饰环。新增的扳机组使用铜色月牙轮廓，与灰色主体区分开。预览时检查侧面空隙、颜色闪烁及主体上下缘是否连接。

## 单件预览

| 部件 | 三角面 | 部件 | 三角面 |
|---|---:|---|---:|
| [握把](preview/grip_preview.png) | 976 | [套筒座](preview/frame_preview.png) | 736 |
| [扳机组](preview/trigger_preview.png) | 304 | [枪管](preview/barrel_preview.png) | 440 |
| [复进簧](preview/recoil_spring_preview.png) | 780 | [套筒](preview/slide_preview.png) | 1152 |
| [击针](preview/firing_pin_preview.png) | 400 | [抽壳钩](preview/extractor_preview.png) | 368 |
| [弹匣](preview/magazine_preview.png) | 408 | 总计 | 5564 |
