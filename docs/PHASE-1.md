# 第一阶段 · 单笔工位交付

基线为 `bc0c4c6`，目标是让装配、撤销、判定和交付都对应玩家实际操作的物品。保留固定工位、原有手枪和霍尔上尉订单。订单报酬只记录在本轮收据中。未接入采购、可支配余额、跨单库存、存档或完整检测工具。订单描述中的来源偏好尚未计分，当前合同核查三项数值。

## 玩一轮

用 Godot 4.7 标准版打开 `game/project.godot`，等待导入后按 F5。Windows 试玩包也可解压后直接打开 `Gunsmith-Junction-7.exe`。

| 操作 | 结果 |
| --- | --- |
| 左键拖动金色角标的零件 | 松手时检查青色目标，变绿代表可安装。错件或落点过远会返回台面 |
| F | 检视指针下的零件或框架。按住左键旋转，再按 F 放回 |
| Esc | 优先退出检视或取消拿取，空手在台面上时撤销 |
| 右键 | 取消拿取或退出单件检视。整枪检视中拆下最后装入的实例 |
| T | 按当前实物提交订单。拒收后可修改再交，成功后锁定成品并保留旋转 |
| R | 仅成功交付后重开本单，清空本轮状态 |
| F11 | 切换全屏 |

## 代码职责

| 模块 | 职责 |
| --- | --- |
| `data/parts/pistol_001.json`、`pistol_layout.json` | 套件基础值、零件顺序及属性、游戏与美术工具共用的布局 |
| `sim/part_catalog.gd` | 读取和校验套件，建立独立于槽位名的实例 ID |
| `sim/assembly_state.gd` | 按顺序保存实际实例的深拷贝，计算进度、返还实际实例、生成预览与唯一收据 |
| `sim/order_evaluator.gd` | 对同一份快照做合同校验，区分无效、未完成、拒收和通过 |
| `sim/ballistics.gd` | 原有无场景依赖的求解器。装配不完整时仅统计已装重量 |
| `interact/workbench_input.gd` | 台面拾取、投影包围盒、合法目标吸附 |
| `scenes/workbench_view.gd` | 三维场景、模型、悬浮轮廓、材质和高亮 |
| `ui/` | 订单面板、操作提示、目标角标和四种提示音 |
| `scenes/main.gd` | 协调输入模式、动画和显示。动画只改变表现，不再重复写入装配进度 |

## 复测

从仓库根目录执行。Windows 请将最后的路径替换为 Godot 4.7 控制台程序。使用 Python 3.12 或 3.13，模型检查需要 NumPy。

```powershell
python -X utf8 tools/test_project.py --godot "C:\Godot\Godot_v4.7-stable_win64_console.exe"
```

自动导入、启动主场景、运行四组测试并严格校验九件模型。测试进程退出异常、出现脚本错误、缺少成功汇总或模型副本不一致都会导致失败。

| 测试文件 | 检查数 | 内容 |
| --- | ---: | --- |
| `run_tests.gd` | 24 | 保留既有求解器样例。显式加载脚本，首次无缓存也可独立执行 |
| `assembly_tests.gd` | 67 | 真实套件、错误数据、重复实例、替换件、返工与封存 |
| `order_tests.gd` | 43 | 合同合法性、边界、异常数据、拒收与重试 |
| `bench_tests.gd` | 33 | 包含原 14 项工位检查。另覆盖导入、取消、检视、旋转、输入互斥与重开 |

工位测试以 60 fps 固定步进，输入经过场景的事件处理函数。另有带渲染的端到端脚本，经 Godot 输入系统逐次拿取九个零件，检查每步进度、父节点和最终交付状态，不使用自动补齐。六张截图写入 `game/shots`，需要图形环境。

```sh
godot --path game --fixed-fps 60 res://addons/dsh_vision/capture_runner.tscn -- --scenario=res://addons/dsh_vision/scenarios/gunsmith.json --out=res://shots
```

## 导出 Windows x64

安装同版本官方 Windows 发布模板。在新副本中把 `tools/windows-release.cfg` 复制到 `game/export_presets.cfg`，已有配置时仅合并对应预设。建好仓库根目录的 `build` 文件夹后执行下面的命令。该预设嵌入资源包，保留 JSON，不包含测试和截图脚本。

```sh
godot --headless --path game --import
godot --headless --path game --export-release "Windows Desktop" ../build/Gunsmith-Junction-7.exe
```

美术资源的生成、同步和严格检查见 [建模工具说明](../tools/modeling/README.md)。
