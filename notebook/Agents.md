# Tern Notebook Plugin — Agents.md

本文档沉淀 Tern 右侧笔记与 Token 热力图面板插件的完整需求规格、技术方案、目录规划与开发约定，作为后续开发与维护的唯一基准。

## 1. 目标概述

在 Tern（Stencil Labs Rust 原生终端，目标基线 `tern 1.0.7`）中实现一个右侧分屏停靠插件面板 `notebook`：

- 上侧为 Markdown 每日笔记编辑区，直连本地 Obsidian Vault。
- 下侧为月历与每日 Token 消耗热力图，默认统计 `agycli` 消耗，底层保留多模型与外部数据源扩展能力。

---

## 2. 需求规格（已确认）

### 2.1 面板容器与交互

- **停靠方式**：Tern 分屏停靠模式（`cx:new_block`），在当前标签页右侧打开独立分屏，不遮挡左侧终端文字，各标签页按需独立开关。
- **默认宽度**：右侧 20%（`dir = "right", ratio = 0.2`），打开后支持拖拽调整宽度。
- **触发方式**：快捷键 `Cmd+Shift+J` 及 Tern 命令面板命令（切换打开与关闭）。
- **内部布局**：日历默认贴紧面板底部边栏（`flex: 0 0 auto`），日历正上方停靠一排水平叠压错落的全局纸质便签条（`flex: 0 0 auto`），上侧 Markdown 编辑区占满其余全部垂直空间；底部日历支持一键折叠收起与展开，Token 统计详情默认收起，点击日期时从日历上方以平滑上滑动效弹出。

### 2.2.1 纸质便签条与悬浮手账纸编辑弹窗

- **全局持久化**：便签不随日历日期切换消失，默认保存在 `<journal_dir>/_stickies.json`，可在 `~/.config/tern/notebook.toml` 通过 `stickies_file` 覆写；首次创建便签时才落盘。
- **叠压错落视觉**：日历面板正上方水平叠放一排纸质索引便签（负横向间距叠压 + 不同探出高度 + 轻微自然倾角），每张便签创建时从 8 色文具调色板中随机分配并持久化颜色，右侧常驻 `+` 新建按钮。
- **鼠标扫过动效与缩略图**：完全在客户端 `panel.luau` + CSS 驱动（零宿主 IPC、零轮询、固定外层命中槽防抖动）。鼠标扫过时目标便签抬起并置顶，两侧相邻便签向外轻倾避让形成拨动波浪动效，同时在上方通过 `tooltip` 顶层锚定弹出微型点阵手账纸缩略图（展示色条、标题与正文前 4 行摘要）。
- **悬浮纸页编辑框**：点击便签或 `+` 在窗口顶层居中展开 `560×420` 点阵手账纸编辑弹窗（通过 `[ui.panel] images` 打包 `assets/paper_dot_grid.png` 并用原生 `ui.canvas` 绘制），带对应颜色顶部页签、标题与正文 500ms 防抖自动保存、随机换色、二次确认删除及点击遮罩 / `Escape` 关闭，且与 Token 统计抽屉保持互斥展开。

### 2.2 上侧 Markdown 编辑区

- **存储路径**：默认 `~/Documents/Obsidian Vault/Brain Evolution/Journal/`，可在 `~/.config/tern/notebook.toml` 覆写；目录不存在时自动递归创建。
- **文件命名**：本地时区当日日期加 `_note.md`，例如 `2026-12-29_note.md`。
- **编辑与预览**：
  - 默认处于纯 Markdown 源码编辑模式。
  - 顶部提供一键切换按钮，在源码编辑与 Markdown 渲染预览之间切换（预览使用 Tern 原生 Markdown 渲染能力）。
- **新建文件策略**：
  - 打开面板时默认停留在当天；若当日 `_note.md` 不存在，立即按内置模板创建并写入磁盘。
  - 点击日历中无笔记文件的历史日期时，**不自动创建**文件；仅在用户主动输入编辑或显式触发新建时才按模板落盘，避免翻看日历产生空笔记。
- **内置默认模板**：

  ```markdown
  ---
  date: {{date}}
  tags:
    - journal
  ---

  ## 今日计划

  ## 随手记

  ## 总结
  ```

- **保存与外部同步（Obsidian 协同）**：
  - 停止输入 500ms 后防抖自动保存到磁盘。
  - 不常驻外部文件监听进程；在切换日期或面板重新获得焦点时从磁盘重读最新文件内容。

### 2.3 下侧日历与 Token 热力图

- **日历视图**：
  - 视觉风格参考 Obsidian Calendar 极简美学并适配 Tern 原生设计系统：粗体月份与年份标题（如 `Dec 2026`）、克制的 `< TODAY >` 导航、大写 `MON..SUN` 周一首列星期头配细底分割线。
  - 默认停留在当天，月视图布局，周一为一周第一天；支持上月 / 下月切换与一键回到今天。
  - 日期格无多余边框：0 消耗为透明中性底色，正消耗使用 GitHub 4 档绿色圆角底色；数字下方居中显示已有 `_note.md` 文件的小圆点标记；今日使用暖色强调，选中日期使用清晰外框高亮。
  - **不需要悬停 Tooltip 功能**。
- **联动与明细展示**：
  - 点击日历某一天时，上侧笔记区同步切换到该日期对应的 `_note.md`（历史空日期不自动创建文件）。
  - Token 统计明细默认隐藏，以保持日历贴紧底边、编辑区视野最大化。
  - 点击日历日期时触发平滑上滑动效（`ui.motion` + CSS ease-out），在日历正上方展开浮层式 Tern 原生 Token 统计抽屉，展示选中日期总计、输入（input）、缓存读取（cache read）、输出（output）、按模型拆分、口径切换以及关闭按钮（支持再次点击同一日期、点击关闭按钮或按 `Escape` 收起）。
- **统计时间边界与时区**：
  - 按本地系统时区切分自然日（00:00:00 至 23:59:59）。
  - **不回溯统计历史 Token**。首次启用插件时持久化记录 `start_date`（如 `2026-12-29`），仅统计 `>= start_date` 的记录，后续自然日持续累计。
- **统计口径与切换**：
  - 日历顶部支持在两种口径之间切换：
    1. **非缓存消耗（默认）**：`input_tokens + output_tokens`。
    2. **含缓存总消耗**：`input_tokens + cache_read_tokens + output_tokens`。
- **配色与分档阈值**：
  - GitHub 经典绿色 4 档热力图阶梯：0 消耗为中性底色，正消耗按 4 档绿色加深。
  - 两套独立阈值，切换口径时自动匹配对应阈值，均支持在配置文件自定义：
    - 非缓存默认阈值：`[200000, 1000000, 3000000]`（即 0 / <200K / 200K–1M / 1M–3M / >=3M）
    - 含缓存默认阈值：`[2000000, 10000000, 30000000]`（即 0 / <2M / 2M–10M / 10M–30M / >=30M）
- **刷新策略**：
  - 面板打开时加载统计数据。
  - 后台每小时增量刷新一次（基于文件修改时间与大小缓存未变化文件）。
  - 日历头部提供手动刷新按钮。

### 2.4 多模型扩展与配置

- **纯聚合 UI**：界面不提供数据源筛选器，所有已接入来源统一合并为每日总消耗与按模型拆解明细。
- **双层扩展机制**：
  1. 插件内 Luau Provider 模块接口（默认内置 `agycli` 适配器）。
  2. 配置文件注册外部命令脚本：任意外部脚本按约定输出标准按日 JSON，自动并入每日聚合结果，无需修改插件代码。
- **配置文件路径**：`~/.config/tern/notebook.toml`。

---

## 3. Tern 1.0.7 技术方案与架构设计

本方案基于本机实测 `tern 1.0.7 (e66a2e0)` 的 `tern.d.luau` 与内置 SDK 文档制定。

### 3.1 Tern 平台约束核对

- 入口文件不支持 `init.luau`，必须使用 `plugin.toml` 声明 `host`、`window` 与 `[ui.<name>]`。
- `plugin.toml` 的 `[ui.<name>]` 中**禁止**填写窗口级 `slot`（如 `overlay.panel`），用于块面板时省略 `slot`（默认 `pane.body`），并在 `[[blocks]]` 中通过 `ui = "panel"` 关联。
- `tern.fs.*` 仅存在于 `host.luau` 和 `window.luau`，**不存在于**受限的 `[ui.panel]` 客户端包中；路径不自动展开 `~`，必须用 `tern.getenv("HOME")` 拼接绝对路径。
- `tern.fs.*` 为同步阻塞调用；窗口回调预算 50ms，宿主回调预算 2s。大规模日志扫描与外部 Provider 命令必须在 `host.luau` 中通过 `tern.process.run` 异步离线程执行，避免触发预算熔断或阻塞 UI。
- Block 使用 `ui = "panel"` 时，`BlockDef<S>` 通过 `model(state, cx)` 向 `panel.luau` 推送数据模型，通过 `event(state, ev, cx)` 接收面板交互事件（替代 `view`）。
- PaneUI 原生支持 `textarea`（本地 IME 与撤销无 IPC 延迟）、`ui.debounce`、`ui.split(key, first, grip, second, basisPoints, true)`（垂直拖拽分栏）、CSS Grid，以及 `model.nativeLeaves[token] = { kind = "markdown", text = ... }` + `ui.embed(key, "native", token)`（原生 Markdown 预览）。

### 3.2 目录结构规划

```text
/Users/lixuekaibit/workspace/tern-plugins/notebook/
├── Agents.md                 # 本文档
├── plugin.toml               # Tern 插件清单 (schema = 1)
├── tern.d.luau               # 由 `tern plugin types .` 生成，供 luau-lsp 检查
├── window.luau               # 窗口层：注册 Cmd+Shift+J 命令，开关右侧 20% 分屏
├── host.luau                 # 宿主层：BlockDef<S>、笔记读写、配置加载、定时刷新、Token 聚合
├── panel.luau                # 客户端 PaneUI：上下分栏、编辑器/预览切换、月历热力图、当日明细
├── panel.css                 # 面板样式：布局、GitHub 4 档绿色阶梯、笔记圆点、折叠态
├── lib/
│   ├── config.luau           # ~/.config/tern/notebook.toml 解析与默认值合并
│   ├── date.luau             # 本地时区日期计算、月历网格生成、UTC ISO8601 转本地日期
│   ├── note.luau             # Journal 目录管理、模板渲染、笔记存在性扫描
│   ├── sticky.luau           # 全局便签 JSON 读写、随机文具色、错落参数与缩略图摘要提取
│   └── providers/
│       ├── init.luau         # Provider 注册表与多源聚合逻辑
│       ├── agycli.luau       # agycli 适配器（调用扫描脚本或增量解析）
│       └── external.luau     # 外部命令脚本 Provider 执行与 JSON 校验
├── assets/
│   └── paper_dot_grid.png    # 4 号点阵手账纸背景素材（<=256KB，供 ui.canvas 原生绘制）
└── scripts/
    └── scan_agycli.py        # 轻量 Python3 增量扫描器（供 tern.process.run 异步调用，零阻塞）
```

> 说明：选用 `scripts/scan_agycli.py`（纯 Python 标准库）由 `host.luau` 通过 `tern.process.run` 异步调用，可彻底避免同步 `tern.fs` 遍历大量 `transcript.jsonl` 时触碰 host 2s Lua CPU 预算，同时精确完成 UTC 时间戳到本地时区自然日的转换与基于 mtime/size 的增量缓存。

### 3.3 `plugin.toml` 清单设计

```toml
schema = 1
id = "notebook"
name = "Notebook"
version = "0.1.0"
description = "Right-side Obsidian daily markdown notebook and token usage calendar."
icon = "book"

host = "host.luau"
window = "window.luau"

[ui.panel]
entry = "panel.luau"
styles = ["panel.css"]

[[blocks]]
id = "panel"
title = "Notebook"
icon = "book"
palette = true
fullscreen = false
ui = "panel"
```

### 3.4 窗口层设计（`window.luau`）

- 注册命令 `tern.command({ id = "toggle", title = "Toggle Notebook Panel", keys = { "cmd+shift+j" }, run = ... })`。
- `toggle` 逻辑：
  1. 获取当前活动窗口与当前标签页的布局树（`cx.session:layout(tab)`）及所有 pane 信息。
  2. 检查当前标签页中是否已存在 kind 为 `notebook.panel` 的 pane：
     - 若存在：调用 `cx.layout:close(paneId)` 关闭。
     - 若不存在：以当前聚焦 pane（或最右侧叶节点）为目标，调用 `cx:new_block("notebook.panel", {}, "beside", { target = targetPane, dir = "right", ratio = 0.2, focus = true })` 在右侧以 20% 宽度打开。
- 焦点同步：监听窗口焦点切换事件（如 `focus` 事件，当焦点重新进入 `notebook.panel` 块时），向面板发送重读信号或在 PaneUI `focus` 事件中触发 `reload_note` 事件给 `host.luau`。

### 3.5 宿主层设计（`host.luau`）

`BlockDef<State>` 核心状态 `State`：

- `config`: 解析后的完整配置（含目录、`start_date`、两套阈值、外部命令列表）。
- `today`: 当日 `YYYY-MM-DD`（本地时区）。
- `selectedDate`: 当前选中日期 `YYYY-MM-DD`（默认 `today`）。
- `viewMonth`: 当前展示月份 `YYYY-MM`（默认当月）。
- `mode`: `"edit" | "preview"`（默认 `"edit"`）。
- `metric`: `"non_cache" | "total"`（默认 `"non_cache"`）。
- `calendarCollapsed`: `boolean`（默认 `false`）。
- `detailOpen`: `boolean`（默认 `false`，不持久化到 `save()`，每次打开保持干净贴底视图）。
- `splitBasis`: `number`（0..10000，默认 `6200`，保留兼容性字段）。
- `note`: `{ date, path, exists, content, revision, dirty, saving, lastSavedAt }`。
- `noteDatesInMonth`: `{ [YYYY-MM-DD]: boolean }`（用于渲染日历小圆点）。
- `usageByDate`: `{ [YYYY-MM-DD]: DailyUsage }`（仅包含 `>= start_date` 的记录）。
- `loadingUsage`: `boolean`，`lastRefreshedAt`: `string?`。

核心流程：

1. **初始化（`init`）**：
   - 加载 `~/.config/tern/notebook.toml`，若配置未显式指定 `start_date`，从 `tern.kv.get("start_date")` 读取；首次运行则写入今日日期到 `tern.kv.set("start_date", today)`，保证后续不再漂移。
   - 确保 Journal 目录存在。
   - 加载今日笔记：若文件不存在，立刻按内置模板创建并写盘。
   - 扫描当前月已有 `_note.md` 文件集合。
   - 立即触发一次异步 Token 扫描，并启动每小时可重入 `tern.timer(3600000, ...)`（`unmount` 与 `unload` 时取消定时器）。
2. **事件处理（`event`）**：
   - `edit_content`（经 PaneUI 500ms 防抖发送）：更新内存内容并写盘（若历史日期尚未创建文件，用户在编辑区输入内容时首次创建落盘，同时刷新当月小圆点）。
   - `create_note`（历史空日期手动新建按钮）：按模板创建当前选中日期文件并切入编辑态。
   - `toggle_mode`：在 `edit` / `preview` 之间切换。
   - `select_date`：若点击已选中日期则切换 `detailOpen` 开关（打开前若当前笔记无未保存改动则重读磁盘）；若点击新日期则切换 `selectedDate`、读取目标日期文件（不自动创建历史空文件）、若跨月则更新 `viewMonth` 与当月小圆点，并将 `detailOpen` 设为 `true` 以滑出 Token 统计抽屉。
   - `close_detail`：将 `detailOpen` 设为 `false`，收起 Token 统计抽屉。
   - `change_month` / `jump_today`：切换 `viewMonth` 或跳回 `today`（跳回今天时若今日无文件则自动创建，并保持 `detailOpen = false` 贴底视图），刷新当月小圆点。
   - `focus_panel`：若 `not state.note.dirty`，从磁盘重读当前选中日期的 `_note.md`；若内容与内存不同则递增 `revision` 通知 PaneUI 更新 `textarea`。
   - `toggle_metric`：在 `non_cache` 与 `total` 间切换。
   - `toggle_calendar`：折叠或展开下侧日历（折叠时同步将 `detailOpen` 设为 `false`）。
   - `resize_split`：保留兼容性事件，保存 `splitBasis`。
   - `refresh_usage`：立即触发一次异步增量 Token 扫描。
3. **模型输出（`model`）**：
   - 返回精简 JSON 模型供 `panel.luau` 渲染，包含 `detailOpen`、`viewMonthShort`（如 `"Dec"`）、`viewYear`（如 `"2026"`）。
   - 当 `mode == "preview"` 时，在 `model.nativeLeaves` 中注入 `preview = { kind = "markdown", text = state.note.content }`，供 `panel.luau` 使用 `ui.embed("md_preview", "native", "preview")` 原生渲染。

### 3.6 客户端 UI 设计（`panel.luau` + `panel.css`）

- 整体结构：
  - 采用纵向弹性布局，上侧编辑区自适应占满剩余空间（`flex: 1 1 auto`），下侧日历停靠区贴紧底边（`flex: 0 0 auto`）。
  - 折叠日历时隐藏月历网格与 Token 抽屉，仅在底部保留一条极窄的折叠摘要条（显示今日消耗摘要与展开按钮），编辑区占满其余空间。
  - Token 统计抽屉仅在 `model.detailOpen` 为 `true` 且日历未折叠时挂载，通过 `ui.motion` 配合 CSS 上滑缓动在日历正上方展开，遵循 Tern 原生视觉变量（细分割线、克制层级、Geist 排版，不使用金属拟物样式）。
- 上侧编辑区：
  - 顶部栏：当前日期标题（如 `2026-12-29`）、保存状态指示、编辑 / 预览切换按钮。
  - 编辑态：`ui.el("editor", ..., "textarea")` + `ui.field` + `ui.debounce("editor", 500)` + `ui.bind("editor", "input")`；仅在 `note.revision` 变化时覆盖编辑器文本，避免打字期间被回写打断光标或 IME。
  - 历史无文件态：空编辑区（带占位提示，开始输入即自动落盘，也提供“按模板新建”快捷按钮）。
  - 预览态：`ui.embed("md_preview", "native", "preview")`。
- 下侧日历停靠区：
  - 头部工具栏：粗体 `MMM YYYY` 月份与年份标题（使用 `viewMonthShort` 与 `viewYear`）、克制的 `< TODAY >` 导航、手动刷新按钮、折叠按钮。
  - 星期头：`MON TUE WED THU FRI SAT SUN`（周一为一周起始，配细底分割线）。
  - 7 列 CSS Grid 日期格：
    - 无多余边框；0 消耗为透明中性底色，正消耗按 `data-level="1".."4"` 映射 GitHub 经典绿色 4 档圆角底色（使用 `light-dark()` 兼容明暗主题）。
    - 今日使用暖色强调，选中日期加清晰外框高亮。
    - 存在笔记文件的日期在数字下方居中展示小圆点（`.has-note`）。
    - 不绑定任何悬停 Tooltip。
- 上滑 Token 统计抽屉（日历正上方）：
  - 头部：选中日期、口径切换（非缓存 / 含缓存）、关闭按钮（并支持 `Escape` 与再次点击同一日期收起）。
  - 概览行：总计数值、输入 / 缓存读取 / 输出三项数值（格式化为 K / M）。
  - 明细区：按模型拆分列表（如 `gemini-4-neon-high: 412K`），若当日无数据则显示简洁空状态。

---

## 4. 数据采集与多模型扩展协议

### 4.1 `agycli` 日志格式（已验证）

- 日志路径：`~/.gemini/antigravity-cli/brain/<conversation-id>/.system_generated/logs/transcript.jsonl`
- 有效计费记录特征：JSONL 每行对象满足 `type == "PLANNER_RESPONSE"`（或存在 `input_tokens` / `output_tokens` 字段）：
  - `created_at`: UTC ISO 8601 时间戳（如 `"2026-12-29T06:07:00Z"`），转换为本地时区日期 `YYYY-MM-DD`。
  - `model`: 模型名称字符串（如 `"gemini-4-neon-high"`）。
  - `input_tokens`: 整数。
  - `cache_read_tokens`: 整数（缺失按 0 处理）。
  - `output_tokens`: 整数。
- 过滤与增量缓存：
  - 忽略转换为本地日期后 `< start_date` 的记录。
  - 缓存文件存放在 `<tern.plugin.data>/agycli_scan_cache.json`，以文件绝对路径为 key 记录 `{ mtime_ns, size, per_day_summary }`；文件未变更时直接复用缓存，仅重扫新增或变化的 `transcript.jsonl`。

### 4.2 统一数据契约（Provider 输出规范）

所有内置 Luau Provider 与外部命令脚本均输出相同结构的按日聚合数据：

```json
{
  "days": {
    "2026-12-29": {
      "input": 124500,
      "cache_read": 1850000,
      "output": 36200,
      "models": {
        "gemini-4-neon-high": {
          "input": 124500,
          "cache_read": 1850000,
          "output": 36200
        }
      }
    }
  }
}
```

- 聚合器将所有启用的 Provider 结果按 `YYYY-MM-DD` 与 `model` 累加合并（纯聚合视图）。
- 执行外部命令脚本时通过环境变量传入 `NOTEBOOK_START_DATE=YYYY-MM-DD` 与 `NOTEBOOK_TZ=<local>`，超时设为 10 秒；单个外部脚本失败仅记录日志并降级跳过，不影响主面板与 `agycli` 统计。

### 4.3 配置文件规范（`~/.config/tern/notebook.toml`）

```toml
# 笔记目录（默认 ~/Documents/Obsidian Vault/Brain Evolution/Journal）
journal_dir = "~/Documents/Obsidian Vault/Brain Evolution/Journal"

# 可选：全局便签数据文件路径（默认 <journal_dir>/_stickies.json）
# stickies_file = "~/Documents/Obsidian Vault/Brain Evolution/Journal/_stickies.json"

# Token 统计起始日期（留空时首次启动自动写入当天并持久化到 plugin kv）
# start_date = "2026-12-29"

# 刷新间隔（秒，默认 3600，即每小时）
refresh_interval_sec = 3600

# 热力图分档阈值（3 个分割点对应 4 档绿色：>0 且 <t1, [t1,t2), [t2,t3), >=t3）
[thresholds]
non_cache = [200000, 1000000, 3000000]
total = [2000000, 10000000, 30000000]

# 可选：扩展外部数据源脚本（输出 4.2 标准 JSON 到 stdout）
# [[providers]]
# name = "claude-code"
# command = ["python3", "/path/to/export_claude_usage.py"]
# enabled = true
```

---

## 5. 分阶段实施路线

1. **阶段一：脚手架与类型校验**
   - 创建 `plugin.toml` 并执行 `tern plugin types .` 生成 `tern.d.luau`。
   - 搭建 `window.luau`、`host.luau`、`panel.luau`、`panel.css` 最小闭环，验证 `Cmd+Shift+J` 在右侧 20% 宽度正常开关。
2. **阶段二：配置、模板与 Markdown 笔记区**
   - 实现 `lib/config.luau`、`lib/date.luau`、`lib/note.luau`。
   - 实现当日自动建档、历史空日期不自动建档、500ms 防抖保存、切日 / 聚焦重读、编辑与原生 Markdown 预览切换。
3. **阶段三：Token 增量采集与扩展架构**
   - 实现 `scripts/scan_agycli.py` 与 `lib/providers/`（含 `agycli.luau` 与 `external.luau`）。
   - 实现 `start_date` 持久化、每小时异步增量刷新、两套阈值分级计算。
4. **阶段四：日历热力图、联动与联调验收**
   - 完成 `panel.luau` 垂直可拖拽分栏、日历折叠、周一首列月历、GitHub 4 档绿色阶梯、笔记小圆点、点击联动与底部紧凑明细区。
   - 使用 `tern plugin link`、`tern plugin reload notebook`、`tern plugin test` 完成端到端验证。

---

## 6. Agent 开发与验证约束

- **本地开发命令**：
  - 链接插件：`tern plugin link /Users/lixuekaibit/workspace/tern-plugins/notebook`
  - 生成类型：`tern plugin types /Users/lixuekaibit/workspace/tern-plugins/notebook`
  - 热重载：`tern plugin reload notebook`
  - 自动化测试：`tern plugin test /Users/lixuekaibit/workspace/tern-plugins/notebook`
- **禁止事项**：
  - 不在 `panel.luau` 中调用 `tern.fs` 或 `tern.process`。
  - 不在 `window.luau` 中同步遍历磁盘或执行耗时计算。
  - 不在点击历史空日期时静默生成模板文件。
  - 不在日期格添加悬停 Tooltip，不在 UI 中添加数据源筛选控件。
  - 未经确认不覆盖用户已有的 Obsidian 笔记内容（写入前核对目标日期与当前编辑缓冲区一致）。
- 规则
  - 尽最大方法控制cpu和内存消耗
  - 减少轮询，定时任务
  - UI设计遵循 Tern 原生视觉风格（克制、通透、Geist 排版、细分割线与系统 CSS 变量），不使用金属拟物风；日历默认贴底边，点击日期以平滑上滑动效展开 Token 统计卡片。
