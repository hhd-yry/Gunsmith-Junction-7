# Gunsmith Junction-7

> 废土里的枪匠模拟。你在三方势力夹缝中的一间工坊里，接单、攒枪、验货、卖钱。

**状态：设计阶段（尚未开工）**

---

## 这是什么

第一人称 3D 枪械组装 + 工坊经营模拟。画面走低模废土风，但底层是真实的系统行为模拟：

- **枪是部件图，不是模型堆。** 端口约束决定装不装得上，软约束决定"装上了会不会出事"。
- **卖枪的深度不在组装，在诊断。** 测速仪、靶纸、抛壳时钟告诉你哪里不对，玩家据此反推。
- **经济系统的核心是信息不对称。** 零件真假、装配好坏、买家底价——一开始你都看不见，得花钱买工具才看得见。

一句话：**你卖的不是枪，是"你判断得有多准"。**

---

## 文档

| 文档 | 内容 |
|---|---|
| [docs/PLAN.md](docs/PLAN.md) | 项目计划书：待拍板决策、范围、技术架构、里程碑、排期 |
| [v1.md](v1.md) | 世界观与叙事设计（后续迁至 `docs/WORLD.md`） |

> 文档冲突时以 `docs/PLAN.md` 的决策记录为准——它是唯一带"已拍板"标记的文档。

---

## 开发环境

- **Godot 4.7.x**（标准版，非 .NET；本项目用 GDScript）
- 下载：<https://godotengine.org/download/windows/>
- 解压即用，无需安装

---

## 快速开始

```bash
git clone https://github.com/hhd-yry/Gunsmith-Junction-7.git
```

用 Godot 打开 `game/project.godot`。

> `game/` 目录尚未建立，结构见 [docs/PLAN.md §4.2](docs/PLAN.md)。

---

## 仓库约定

- `main` 永远可玩、可构建
- 功能分支 `feat/<名字>`，合并前必须能启动
- 里程碑打 tag：`m0-interaction`、`m1-sim` …
- 提交信息遵循 [Conventional Commits](https://www.conventionalcommits.org/)：
  `feat(sim): 加入导气系统循环指数`
- **所有可调数值集中在 `game/data/balance.json`**，脚本里不写魔法数字
- **内容即数据**：零件、订单、新闻、对话都是 JSON，脚本里不硬编码字符串
- `.godot/` 是导入缓存，已 gitignore，**不要提交**

---

## 授权

TBD
