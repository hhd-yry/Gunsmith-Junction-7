# 审查交接说明 / REVIEW BRIEF

> 给接手审查的 AI 或开发者。读完这一页应该就能定位问题。
> 维护者：单人独立开发，非专业程序员，靠 AI 辅助迭代。

---

## 1. 仓库与运行环境

| 项 | 值 |
|---|---|
| 本地路径 | `D:\yry's world\First_test\Gunsmith-Junction-7` |
| 远端 | <https://github.com/hhd-yry/Gunsmith-Junction-7> |
| 引擎 | **Godot 4.7.2 stable**（标准版，非 .NET） |
| 引擎可执行文件 | `D:\yry's world\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe` |
| 主场景 | `game/scenes/main.tscn` |
| 语言 | GDScript |

### 运行游戏

用 Godot 打开 `game/project.godot`，按 F5。

### 运行单元测试

```bash
godot --headless --path game --script res://tests/run_tests.gd
```

退出码 `0` = 全部通过（当前 24 项）。**求解器测试是唯一有自动化覆盖的部分。**

### 无头冒烟测试（检查脚本能否加载）

```bash
godot --headless --path game --quit-after 90
```

### 自动化截图（验证画面与交互）

```bash
godot --path game res://addons/dsh_vision/capture_runner.tscn \
      -- --scenario=res://addons/dsh_vision/scenarios/gunsmith.json --out=res://shots
```

会**弹出一个 960×540 窗口约 10 秒**，用 JSON 脚本驱动一段固定交互序列
（悬停 → F 检视 → 拖拽装入 → 整枪检视），把每一步截图到 `game/shots/`
（已 gitignore）。这是没有人工试玩时唯一能验证画面布局与交互是否生效的手段。

夹具来自独立仓库 [DSH-plugin](https://github.com/hhd-yry/DSH-plugin)，
通用、不绑定本项目。步骤类型见该仓库的 `docs/scenario-format.md`。

**坐标是硬编码的**（基于 960×540 视口）。改动布局后，先看 `01_idle.png`
重新校准 `scenarios/gunsmith.json` 里的坐标。

> `main.gd` 里的 `_debug_mouse` 就是给夹具用的：设置后覆盖真实鼠标位置，
> 从而能在不移动系统光标的情况下驱动射线拾取。生产逻辑不受影响。

---

## 2. 项目结构

```
game/
├── project.godot          引擎配置（960x540 内部分辨率，最近邻采样）
├── scenes/
│   ├── main.tscn          主场景（只有一个根节点 + 脚本）
│   └── main.gd            ★ 全部玩法逻辑（约 980 行，问题集中在这里）
├── sim/
│   └── ballistics.gd      弹道/循环求解器（纯函数，已测试）
├── tests/
│   └── run_tests.gd       24 项单元测试
└── data/
    └── balance.json       所有可调数值
```

---

## 3. 架构约定（改动时请遵守）

1. **`sim/` 下不得引用任何 Node、不得播放音效、不得访问场景树。**
   给定配置字典 → 返回结果字典，必须能无头单元测试。
2. **所有可调数值放 `data/balance.json`**，脚本里不写魔法数字（目前 `main.gd` 里还有一批视觉常量，属于已知技术债）。
3. **内容即数据**：零件/订单/新闻最终都应从 JSON 加载。
4. **不引入第三方插件**（GUT 等），测试用自写的极简断言。

---

## 4. 当前玩法状态

### 已实现

- 固定俯视工位（60° 俯角），相机不可移动
- 台面 9 个方块零件，悬停高亮 + 名称提示
- **F 键检视**：零件/整枪飞到屏幕中间，拖动旋转，再按 F 放下
- **拖拽装入**：按住零件拖到框架槽位，松手按顺序装入
- 框架是半透明全息模板，当前槽位高亮
- 整枪检视中右键拆卸最后一个零件
- 右侧面板：装配进度 + 实时的弹道求解读数
- 弹道求解器：初速 / 循环指数 / 抛壳时钟 / 精度 / 后坐

### 未实现（不要当成 bug）

- 经济系统（买、卖、声望、订单）
- 叙事层（终端、顾客、新闻）
- 存档
- 真实 3D 模型（目前全是方块占位）

---

## 5. ★ 已知问题与高危区域

> 交互逻辑没有自动化测试，且开发者无法实际操作游戏验证手感。
> 以下是我自己判断最可能出问题的地方。

### P0 · 交互状态机（`_unhandled_input` 与 `_toggle_focus` / `_escape`）

文件里用 `enum Mode { IDLE, PART_FOCUS, FRAME_FOCUS }` 管理三个状态。
可疑点：

- **状态切换没有统一出口**。`_enter_part_focus` / `_exit_part_focus` /
  `_enter_frame_focus` / `_exit_frame_focus` 各自改 `_mode`，
  中途被打断（例如检视动画还在跑时按 F）可能出现状态与视觉不一致。
- `_mode != Mode.IDLE` 时左键按下直接 `return`，不会再记录 `_press_target`，
  但松开时 `_on_left_release` 仍会执行——需要确认不会产生幽灵拖拽。
- `_physics_process` 在 `_mode != IDLE` 时提前返回，导致 `_hovered` 不更新但
  高亮状态可能残留。

### P0 · Tween 冲突

同一个零件可能同时被 `_place` / `_return_part` / `_enter_part_focus` /
`_finish_undo` 的 tween 操作。目前只有 `_gun_tween` 做了 kill，
**零件身上没有保存 tween 引用**，连续快速操作可能互相覆盖。

建议：给零件身上缓存 tween，或在动画期间加统一锁。

### P1 · `reparent` + `collision_layer` 状态耦合

零件在三个地方之间搬移：

- 台面：`reparent(self, true)` + `collision_layer = 1`
- 已装入：`reparent(_gun_root, true)` + `collision_layer = 0`
- 检视中：`reparent(self, true)` + `collision_layer = 0`

这是三条独立的赋值，没有单一函数保证一致性。若在 tween 中途撤销，
可能留下"层是 1 但挂在 gun_root 下"这类非法状态。

### P1 · `_busy` 守卫不完整

`_place` 设置 `_busy = true`，`_finish_place` 清除。
但 `_grab_part`、`_enter_part_focus`、`_undo` 都**没有检查 `_busy`**。
快速操作可能重复触发。

### P1 · 拾取逻辑

`_pick_near_mouse()` 用屏幕空间距离兜底（38 像素）。
副作用：当两个零件在屏幕上重叠时，可能抓到"看起来在后面"的那个。
另外它在 `_physics_process` 里每帧遍历所有零件，性能可接受但逻辑不严谨。

### P2 · 高亮与红色拒绝闪烁冲突

`_reject` 用 tween 定时器在 0.25 秒后关闭 emission，
如果期间该零件被重新高亮，计时器会把高亮一起关掉。

### P2 · `_refresh_message()` 与检视提示互相覆盖

`_refresh_all()` 会调用 `_refresh_message()` 清空底部文字，
可能把检视模式的提示语清掉。

---

## 6. 请重点检查什么

按优先级：

1. **状态机是否有无法退出的状态**（按了某个键之后所有操作失效）
2. **Tween / reparent / collision_layer 三者是否可能不同步**
3. **快速连点、拖拽中途取消、检视中途装卸**这类操作序列会不会崩或卡死
4. `sim/ballistics.gd` 的物理关系是否单调正确（已有测试，但可扩充边界用例）
5. GDScript 类型推导与空引用（`get_meta` 返回 Variant 的地方）

---

## 7. 风格要求

- 注释用中文，标识符用英文。
- 不重构整体架构，只修 bug 与加固状态一致性。
- 修改后必须能通过：
  - `godot --headless --path game --quit-after 90`（无脚本错误）
  - `godot --headless --path game --script res://tests/run_tests.gd`（24 项全过）
