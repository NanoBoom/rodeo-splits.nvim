# `rodeo-splits.nvim` 实现方案设计文档

本文档定义 `rodeo-splits.nvim` 的架构、模块职责、`rodeo` 最小补丁清单、用户配置与分阶段实施/测试计划，目标是在 Neovim 与 `rodeo` 之间提供低延迟、双向无缝的分屏导航、缩放、自动 unzoom 与边缘回绕体验，同时与原版 `herdr` 和 `tmux` 完全隔离共存。

---

## 1. 背景、设计原则与目标

### 1.1 为什么重写 `rodeo-splits.nvim`，而不是复用/魔改 `herdr-splits.nvim`

参考 [herdr-splits.nvim](file:///Users/fanlz/Projects/NanoBoom/herdr-splits.nvim) 的实现后，两者在运行模型上存在本质差异：

1. **没有插件管理器开销**：`rodeo` 明确移除了 Herdr 的插件系统（[build.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/config/src/keymap/build.rs#L301-L306) 与 [actions.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/actions.rs#L785) 均禁用了 `type = "plugin_action"`，也不存在 `herdr-plugin.toml` 或 `plugin install|link|config-dir`）。重写后可直接砍掉 `herdr-plugin.toml`、`sync.lua`（127 行）以及 `conf.lua` 中的旧版迁移与插件目录探测逻辑。
2. **多复用器零冲突共存**：本机可同时安装 `/opt/homebrew/bin/herdr` 与 `/Users/fanlz/.local/bin/rodeo`。`rodeo-splits.nvim` 通过 `rodeo` 独有的 `RODEO_CTL_SOCKET` 作为核心会话指纹，与 `herdr-splits.nvim`、`smart-splits.nvim` 互不干扰。
3. **更低的按键延迟与更强的安全性**：
   - **Neovim 侧调用合并**：单次 `rodeo pane edges --current` 同时返回 4 方向边缘标志与 `layout.zoomed`，把原本 `layout` + `edges` 多次查询合并为 1 次。
   - **Shell 侧零外部 fork**：`scripts/rodeo-nav.sh` 与 `scripts/rodeo-resize.sh` 仅使用纯 POSIX `/bin/sh` 内建参数展开和 `case` 匹配解析 JSON 与 conf 文件，避免 macOS 上每次按键 fork `grep` / `sed` / `head` / `tail`。
   - **超时保护**：所有 `vim.system` 调用统一设置 `timeout`（默认 `1000ms`），防止 `hc` 异常时卡死 Neovim UI。

### 1.2 设计原则

- **奥卡姆剃刀**：只保留 `rodeo` 真正需要的模块和配置，不引入任何插件同步、兼容层或历史迁移负担。
- **契约解耦**：仅通过 `rodeo` 公开 CLI（JSON 输出）交互，不直接耦合 `ctl` socket 内部私有协议。
- **单向依赖**：严格禁止 Lua 模块循环 `require`。
- **失败安全**：任何子进程超时、CLI 报错或配置文件异常都必须安全降级，绝不中断编辑或抛出未捕获异常。

### 1.3 目标（MVP 范围）与非目标

- **目标（MVP）**：
  - 双向无缝导航：`<C-h/j/k/l>`（支持自定义 `nav_keys` 及 Vim `count` 前缀，如 `3<C-h>`）。
  - 双向无缝缩放：`<M-S-Left/Down/Up/Right>`（默认，与现有 `herdr-splits.lua` 一致；支持自定义 `resize_keys`、`default_amount`、`neovim_amount` 与 `count` 前缀）。
- 智能窗口分类：忽略 sidebar（`neo-tree`、`NvimTree`、`snacks_*`、`aerial`、`dadbod-ui` 等）、处理真浮窗与嵌入式浮窗（`zindex < floating_zindex_max`）、保护命令行窗口（`q:`/`q/`/`q?` 防 `E11`）。
- 缩放联动与边缘行为：离开 zoomed pane 自动 unzoom（可配置 `unzoom_on_nav`）、Neovim 边缘策略 `at_edge`（`wrap` / `stop` / `split` / `function`）、`rodeo` pane 边界策略 `nav_at_edge`（`wrap` / `stop`）。
- 共享配置同步：通过 `~/.config/rodeo/rodeo-splits.conf` 自动保持 Lua 侧与 Shell 脚本侧配置一致。
- 内置诊断：`:checkhealth rodeo-splits`。

**非目标（Non-Goals）：**
- 不在 `rodeo` 中实现 Herdr 插件管理器（`plugin_action` / `herdr-plugin.toml`）。
- 不直接连接 `RODEO_CTL_SOCKET` 调用内部私有 RPC。
- MVP 暂不包含 `swap_buf_*`（交换 buffer）功能，留作按需演进。

---

## 2. 现状分析：`rodeo` 已有能力与最小补齐清单

### 2.1 现有 CLI 契约核对（已 100% 兼容）

| 能力 | `rodeo` 现有实现 | 关键行为与兼容性说明 |
| :--- | :--- | :--- |
| Pane 身份环境变量 | [terminal_env.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/terminal_env.rs#L94-L106) | 强制注入 `HERDR_ENV=1`、`HERDR_WORKSPACE_ID`、`HERDR_TAB_ID`、`HERDR_PANE_ID`、`RODEO_CTL_SOCKET`（不可被 `--env` 覆盖） |
| `pane process-info --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L290-L324) | 返回 `process_info.pane_id` 与 `foreground_processes[].name`（含 `argv` / `pid`） |
| `pane current --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L173-L198) | 兜底解析当前 `pane_id` |
| `pane edges --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L417-L457) | 同时返回 `edges.{left,right,up,down}` 与 `edges.layout`（含 `zoomed` 与 `panes`）；zoom 时 4 方向边缘均为 `true` |
| `pane layout --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs) | 返回 `result.layout.{zoomed,focused_pane_id,panes,splits}` |
| `pane zoom --off --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L715-L845) | 经 `ctl` socket 即时生效 |
| `pane focus --direction <dir> --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L459-L582) | 经 `ctl` socket 即时切焦点，无邻居时返回 `changed: false, reason: "no_neighbor"` |
| `pane resize --direction <dir> --amount <ratio> --current` | [pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L584-L713)、[resize.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/doc/src/resize.rs#L10-L50) | 比例语义（如 `0.03` = 3%）与 `herdr-splits.nvim` 一致 |
| `pane send-keys <pane_id> <key>` | [keys.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/keys.rs)、[ctl.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/ctl.rs#L322-L360) | 支持 `ctrl+h/j/k/l`、`alt+shift+left/...` 等；`write_pane_sync` 直接写入 PTY，**不重入** `rodeo` 的 `Keymap`，天然无按键死循环 |

### 2.2 `rodeo` 上游兼容最小补丁（共 4 处，纯增量、零破坏）

不触碰 `crates/hc/`、`crates/rodeo/src/app/docs.rs`、`crates/rodeo/src/actions.rs`（**严格保留上游 `/bin/sh -lc` 行为**）或 `rodeo::app::Options`，仅做以下向后兼容的最小改动：

1. **[terminal_env.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/terminal_env.rs#L83-L106)（`build_env`）+ [spawn.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/app/spawn.rs#L94-L108) / [hc_ops.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/hc_ops.rs#L327-L340)**
   - 仅在本地 pane（`machine.is_none()`）通过 `std::env::current_exe()` 默认注入 `HERDR_BIN_PATH`（放在 `user_env` 之前，保留 `--env` 覆盖能力；绝不把本机路径传给远程 SSH 机器）。
2. **[popup.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/popup.rs#L120-L146)（`App::active_env`）**
   - 仅在本地（`machine.is_none()`）补充注入 `HERDR_BIN_PATH`、`RODEO_CTL_SOCKET`（来自 `self.ctl`）与 `HC_SESSION`（若存在），确保 `[[keys.command]]` (`type = "shell"`) 在多 session / 多 `rodeo` 实例并发时精准命中当前实例；远程命令保持仅注入 `HERDR_ACTIVE_*`。
3. **[hc_ops.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/hc_ops.rs#L474-L486)（`resolve_caller_pane`）**
   - 当 `HERDR_PANE_ID` 与 `HC_TERMINAL_ID` 均不存在时，回退读取 `HERDR_ACTIVE_PANE_ID`，使 `[[keys.command]]` (`type = "shell"`) 可直接调用 `rodeo pane ... --current`。
4. **[pane_layout.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/handlers/pane_layout.rs#L459-L582)（`pane focus --pane <id>`）**
   - 新增无 `--direction` 时的直达 `--pane <id>` 模式，用于 3+ pane 布局下的精确首尾回绕；原有 `--direction` 用法 100% 兼容（`--current` 无 `--direction` 仍返回退出码 `2`）。

> **同步文档**：合入上游时同步更新 [parity.md](file:///Users/fanlz/Projects/NanoBoom/rodeo/docs/parity.md#L97)，注明本地 `[[keys.command]]` (`type = "shell"`) 会额外获得 `HERDR_BIN_PATH` 和 `RODEO_CTL_SOCKET`。

### 2.3 与 `herdr-splits.nvim` 的精简对比

| 维度 | `herdr-splits.nvim` | `rodeo-splits.nvim` | 变化说明 |
| :--- | :--- | :--- | :--- |
| 插件 manifest | `herdr-plugin.toml` | 无 | **删除**（`rodeo` 无插件系统） |
| 远端同步 | `lua/herdr-splits/sync.lua`（127 行） | 无 | **删除** |
| 共享配置 `conf.lua` | 236 行（含 `plugin config-dir` 调用与 legacy 迁移） | ~110 行（仅读写 `~/.config/rodeo/rodeo-splits.conf`） | **大幅精简** |
| Neovim 边缘检测 | 先 `pane layout --current`，再 `pane edges --current` | 单次 `pane edges --current` 同时取 `edges` + `zoomed` | **合并减半** |
| Shell 解析 | `grep` / `sed` / `head` / `tail` 多次 fork | 纯 POSIX `/bin/sh` 内建展开与 `case` | **零外部 fork** |
| CLI 超时 | `vim.system(...):wait()` 无超时 | 统一 `timeout = cli_timeout_ms`（默认 `1000ms`） | **新增增强** |
| 会话隔离 | `HERDR_ENV=1` + `HERDR_PANE_ID` | `RODEO_CTL_SOCKET` 非空 + `HERDR_ENV=1` + `HERDR_PANE_ID` | **隔离增强** |

---

## 3. 整体架构与双向数据流

```mermaid
flowchart TD
    subgraph User["用户按键输入"]
        K1["ctrl+h/j/k/l (导航) 或 alt+shift+方向 (缩放)"]
    end

    subgraph Rodeo["rodeo TUI 进程"]
        KM["Mode::Terminal 拦截 [[keys.command]]"]
        SH["scripts/rodeo-nav.sh / rodeo-resize.sh (POSIX sh)"]
        PI["rodeo pane process-info --current"]
        SK["rodeo pane send-keys pane_id chord"]
        CTL["ctl.rs write_pane_sync (直写 PTY, 不重入 Keymap)"]
        RE["rodeo pane edges --current"]
        RZ["rodeo pane zoom --off --current"]
        RF["rodeo pane focus / resize --current"]
    end

    subgraph Nvim["Neovim 进程 (rodeo-splits.nvim)"]
        NV["nav.lua / resize.lua"]
        WC["win.lua 窗口分类 (浮窗 / 嵌入浮窗 / cmdwin / sidebar / 普通 split)"]
        LM["本地 wincmd / vertical resize"]
        RD["rodeo.lua 单次 pane edges --current"]
        DE["决策: unzoom / 跨 pane / at_edge + nav_at_edge"]
    end

    K1 --> KM
    KM -->|"type = shell"| SH
    SH --> PI
    PI -->|"前台为 vim/nvim"| SK
    SK --> CTL
    CTL -->|"按键进入 Neovim"| NV
    PI -->|"非 vim/nvim"| RE
    RE -->|"zoomed 且 unzoom_on_nav=true"| RZ
    RZ --> RE
    RE --> RF

    NV --> WC
    WC -->|"普通/有效嵌入浮窗"| LM
    LM -->|"窗口变化"| DoneLocal["完成 (留在 Neovim)"]
    LM -->|"到达 Neovim 边缘"| RD
    WC -->|"真浮窗"| RF
    RD --> DE
    DE -->|"zoomed 且 unzoom_on_nav=true"| RZ
    DE -->|"有邻居或对侧回绕"| RF
    DE -->|"留在 Neovim"| LM
```

---

## 4. 仓库目录结构与模块职责

```text
rodeo-splits.nvim/
├── docs/
│   └── design.md                  # 本文档
├── plugin/
│   └── rodeo-splits.lua           # runtimepath 懒加载引导 (仅设置 loaded 标志)
├── lua/
│   └── rodeo-splits/
│       ├── init.lua               # 对外公共 API (setup, move_cursor_*, resize_*, add_ignored_*)
│       ├── config.lua             # 默认配置、setup 合并与类型定义
│       ├── conf.lua               # rodeo-splits.conf 原子读写 + Neovim→rodeo 键位转换
│       ├── rodeo.lua              # 会话检测、二进制解析、单次 edges 查询与 CLI 封装
│       ├── win.lua                # 窗口几何、浮窗/嵌入浮窗、cmdwin、sidebar 判定
│       ├── nav.lua                # 导航核心状态机 (本地移动 → unzoom → 跨 pane → at_edge)
│       ├── resize.lua             # 缩放核心状态机 (位置感知 +/- → 满屏委托 rodeo)
│       └── health.lua             # :checkhealth rodeo-splits
├── scripts/
│   ├── rodeo-nav.sh               # 纯 POSIX /bin/sh 导航转发脚本
│   └── rodeo-resize.sh            # 纯 POSIX /bin/sh 缩放转发脚本
├── tests/
│   ├── minimal_init.lua           # headless Neovim 测试引导
│   ├── test_config.lua            # 配置默认值、合并与 ignore 列表测试
│   ├── test_conf.lua              # 键位转换、D- 修饰键校验、conf 原子写入与幂等跳过测试
│   ├── test_rodeo.lua             # 会话判定、bin 优先级、edges/zoomed 解析与超时测试
│   ├── test_win.lua               # 浮窗、嵌入浮窗祖先解析、sidebar、cmdwin 测试
│   ├── test_nav.lua               # 导航各分支、unzoom、wrap/stop/split/fn、count 测试
│   ├── test_resize.lua            # 方向 +/- 算符、满屏委托、sidebar 屏蔽、zoom 保护测试
│   └── scripts_test.sh            # mock rodeo 的 POSIX 脚本契约测试
├── Makefile                       # make test (lua headless + scripts_test.sh)
└── README.md                      # 安装与配置指南
```

### 模块依赖拓扑（严格无环）

```mermaid
flowchart LR
    init["init.lua"] --> config["config.lua"]
    init --> nav["nav.lua"]
    init --> resize["resize.lua"]
    nav --> config
    nav --> rodeo["rodeo.lua"]
    nav --> win["win.lua"]
    resize --> config
    resize --> rodeo
    resize --> win
    rodeo --> config
    win --> config
    config --> conf["conf.lua"]
    health["health.lua"] --> config
    health --> rodeo
    health --> win
```

### 公开 API（`lua/rodeo-splits/init.lua`）

```lua
require('rodeo-splits').setup(opts)
require('rodeo-splits').move_cursor_left(opts)   -- opts?: { same_row?: boolean, at_edge?: string|function }
require('rodeo-splits').move_cursor_down(opts)
require('rodeo-splits').move_cursor_up(opts)
require('rodeo-splits').move_cursor_right(opts)
require('rodeo-splits').resize_left(amount)      -- amount?: number (默认 config.default_amount * count1)
require('rodeo-splits').resize_down(amount)
require('rodeo-splits').resize_up(amount)
require('rodeo-splits').resize_right(amount)
require('rodeo-splits').add_ignored_filetype(name)
require('rodeo-splits').add_ignored_buftype(name)
```

---

## 5. 核心设计与关键边界处理

### 5.1 会话检测与多复用器共存

- **`rodeo.is_in_session()`** 默认判定条件（全部满足才视为在 `rodeo` 内）：
  1. `vim.env.RODEO_CTL_SOCKET` 非空（区分 `rodeo` 与原版 `herdr` 的核心标志）。
  2. `vim.env.HERDR_ENV == '1'`。
  3. `vim.env.HERDR_PANE_ID` 非空。
- **二进制解析顺序**：`config.rodeo_bin` > `vim.env.RODEO_BIN_PATH` > `vim.env.HERDR_BIN_PATH` > `'rodeo'`。
- **共存保证**：用户可同时配置 `rodeo-splits.nvim`（`cond = vim.env.RODEO_CTL_SOCKET ~= nil and vim.env.RODEO_CTL_SOCKET ~= ''`）和 `herdr-splits.nvim`（`cond = vim.env.HERDR_ENV == '1' and (vim.env.RODEO_CTL_SOCKET == nil or vim.env.RODEO_CTL_SOCKET == '')`），在 `rodeo`、`herdr`、`tmux` 三个环境中互不抢键。

### 5.2 共享配置（极简 `conf.lua`）

- **路径优先级**：
  1. `vim.env.RODEO_SPLITS_CONFIG`（非空时）
  2. `${XDG_CONFIG_HOME:-$HOME/.config}/rodeo/rodeo-splits.conf`
- **写入字段（仅 10 项）**：
  ```ini
  # rodeo-splits-generated-v1
  nav_key_left=ctrl+h
  nav_key_down=ctrl+j
  nav_key_up=ctrl+k
  nav_key_right=ctrl+l
  resize_key_left=alt+shift+left
  resize_key_down=alt+shift+down
  resize_key_up=alt+shift+up
  resize_key_right=alt+shift+right
  unzoom_on_nav=true
  nav_at_edge=wrap
  ```
- **写入策略**：
  - 内容与磁盘字节完全一致时跳过写盘（保留 `mtime`，降低多 Neovim 实例并发竞争）。
  - 变更时写入同目录唯一临时文件 `<path>.tmp.<pid>.<hrtime>`，检查 `write` 与 `close` 均成功后 `os.rename` 原子替换；失败则清理临时文件并 `vim.notify(..., WARN)`，不阻塞启动。
- **键位转换规则（Neovim → `rodeo` chord）**：
  - `C` → `ctrl`，`M`/`A` → `alt`，`S` → `shift`
  - 特殊键名小写映射：`Left`→`left`、`Right`→`right`、`Up`→`up`、`Down`→`down`、`CR`/`Enter`/`Return`→`enter`、`Esc`/`Escape`→`esc`、`Tab`→`tab`、`Space`→`space`、`BS`/`Backspace`→`backspace`、`Del`/`Delete`→`delete` 等。
  - **重要校验**：[keys.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/api/keys.rs#L17-L29) 仅支持 `ctrl`/`control`、`alt`/`meta`、`shift`，**不支持 `cmd`/`super`（即 Neovim `<D-...>`）**。转换层遇到 `D-` 时应返回 `nil` 并发出明确 `WARN` 提示，避免生成运行时必败的非法 chord。

### 5.3 单次 `pane edges --current` 聚合查询

`rodeo pane edges --current` 的实际响应已同时包含边缘状态和布局快照：

```json
{
  "ok": true,
  "result": {
    "type": "pane_edges",
    "edges": {
      "pane_id": "p1",
      "left": true,
      "right": false,
      "up": true,
      "down": true,
      "layout": {
        "zoomed": false,
        "focused_pane_id": "p1",
        "panes": [ ... ]
      }
    }
  }
}
```

`rodeo.get_pane_state()` 单次调用即返回：

```lua
{
  pane_id = 'p1',
  edges = { left = true, right = false, up = true, down = true },
  zoomed = false,
  panes = { ... },
}
```

- 在常规导航时只需 **1 次** 子进程调用（`herdr-splits.nvim` 需先 `layout` 再 `edges` 共 2 次）。
- 仅在 `zoomed == true` 且 `unzoom_on_nav == true` 时执行 `pane zoom --off --current`，然后再重试本地移动并重读 1 次 `get_pane_state()`。

### 5.4 纯 POSIX `/bin/sh` 零 fork 解析设计

为减少 macOS 上的按键延迟，[rodeo-nav.sh](file:///Users/fanlz/Projects/NanoBoom/rodeo-splits.nvim/scripts/rodeo-nav.sh) 与 [rodeo-resize.sh](file:///Users/fanlz/Projects/NanoBoom/rodeo-splits.nvim/scripts/rodeo-resize.sh) 遵循以下约束：

1. 使用 `/bin/sh` shebang + `set -eu`，**不调用** `grep`、`sed`、`awk`、`head`、`tail`、`jq`。
2. **读取 `rodeo-splits.conf`**：用 `while IFS='=' read -r k v; do ... done < "$config_path"` 逐行匹配，忽略 `#` 注释和空行，裁剪前后空白（parameter expansion），同名键后写覆盖前写。无 conf 文件时使用内置默认值，开箱即用。
3. **支持命令行覆盖**：脚本参数优先于 conf（例如 `rodeo-nav.sh <dir>`、`rodeo-resize.sh <dir> [amount]`），方便用户在 `rodeo/config.toml` 中按需直接传缩放步长。
4. **JSON 字段精准提取**（同时兼容紧凑 JSON `"key":val` 与带空格 JSON `"key": val`）：
   - 先用 POSIX 参数展开把输出去掉 `"` 以外的无关空白差异（或剥离 `: ` 为 `:`），按字段片段截取：
   - **`is_vim` 检测**：从 `"foreground_processes":[` 之后截取数组内容，再从中匹配 `"name":"<proc>"`，仅识别 `vim` / `nvim` / `gvim` / `view` / `vimdiff` / `nvimdiff` 等前景编辑器进程（避免误命中 pane 标题或 cwd 里的 `nvim` 字符串）。
   - **`pane_id` 提取**：优先取 `process-info` 内的 `"pane_id":"..."`；缺失时回退调用 `rodeo pane current --current`。
   - **`edges` / `zoomed` 提取**：在 `pane edges --current` 输出中直接用 `case` 匹配 `*"\"zoomed\":true"*` 与 `*"\"$dir\":true"*`（均在去除冒号后空白的副本上匹配）。
5. **故障回退**：`process-info` 调用失败时按非 vim 路径继续；`rodeo` 执行失败直接退出非零，不影响 Neovim。

### 5.5 Neovim 特殊窗口处理矩阵

| 窗口类型 | 判定条件 | 导航行为 | 缩放行为 |
| :--- | :--- | :--- | :--- |
| 普通 split | `relative == ''` 且非 sidebar/cmdwin | 优先 `wincmd`；到边缘则委托 `rodeo` | 非满宽/高时按位置 +/- 本地 `resize`；单维占满且未 zoom 时委托 `rodeo` |
| 真浮窗 | `relative ~= ''` 且 `zindex >= floating_zindex_max`（默认 `50`） | 直接委托 `rodeo pane focus` | 直接委托 `rodeo pane resize` |
| 嵌入式浮窗（有正常祖先） | `relative ~= ''` 且 `zindex < floating_zindex_max`，沿 `relative == 'win'` 可回溯到同 tab normal win | 以祖先 split 为几何参考，直接 focus 目标相邻 window（不短暂切焦点到祖先） | 以祖先 split 为几何参考在 `nvim_win_call` 中执行缩放并保持浮窗焦点 |
| 嵌入式浮窗（无合法祖先） | 环路 / 跨 tab / 非 `win` 相对浮窗 | 静默 no-op | 静默 no-op |
| Sidebar | 命中 `ignored_filetypes` / `ignored_buftypes` /（可选）`previewwindow` | 禁止 `split`；保留 `wrap` 与跨 pane 导航，方便离开 sidebar | 禁止委托 `rodeo` 缩放 |
| 命令行窗口 (`q:`/`q/`/`q?`) | `vim.fn.getcmdwintype() ~= ''` | 禁止 `wincmd`（防 `E11`）；边缘时委托 `rodeo` | 豁免 `nofile` 限制，全宽时允许横向缩放 `rodeo` pane |
| Count 前缀 | `vim.v.count1 > 1` | 传给 `wincmd`；`count > 1` 时禁用边缘 `wrap` 避免意外折返 | `neovim_amount * count1` / `default_amount * count1` |
| `move_cursor_same_row` | `true` 时左右切换保持屏幕行号 | 计算 `winline() + win_pos[1]`，移动后执行 `normal! <row>H` | 不适用 |

### 5.6 3+ Pane 边缘回绕（已纳入 Phase 0）

- 通过 Phase 0 新增的 `rodeo pane focus --pane <id>` 支持，`nav.lua` 与 `rodeo-nav.sh` 均可直接读取 `pane edges --current` 返回的 `layout.panes[].rect` 坐标，在边缘时精准跳转到对侧最远（且垂直轴重叠优先）的 pane，在 2 pane 与 3+ pane 布局下均实现精确首尾回绕。
- 若因异常未计算到 `wrap_id`，则优雅回退至 `rodeo pane focus --direction <opp> --current`。

### 5.7 超时、容错与可观测性

- **统一超时**：`rodeo.lua` 所有 `vim.system` 调用传入 `{ text = true, timeout = config.cli_timeout_ms }`（默认 `1000`）。超时或非零退出码均视为查询失败并返回 `nil` / `false`。
- **`:checkhealth rodeo-splits`** 检查项：
  1. 会话环境：`RODEO_CTL_SOCKET`、`HERDR_ENV`、`HERDR_PANE_ID`、`HERDR_BIN_PATH` 状态。
  2. 二进制解析：最终选中的 `rodeo` 路径及 `vim.fn.executable()` 结果。
  3. 实时往返探测：执行一次 `rodeo pane edges --current`，输出耗时（ms）、`pane_id`、`zoomed` 与 4 方向边缘标志。
  4. 共享配置：`rodeo-splits.conf` 路径、是否存在与权限状态。
  5. 当前窗口分类：`is_floating`、`is_embedded_floating_window`、`is_ignored_win`、`is_command_line_window`。

---

## 6. 用户配置方案（落地示例）

### 6.1 `rodeo` 配置（基于 [config.toml](file:///Users/fanlz/dotfiles/rodeo/config.toml)）

关键点：内置动作优先级高于 `[[keys.command]]`（见 [build.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/config/src/keymap/build.rs)），因此必须将直接快捷键 `ctrl+h/j/k/l` 从 `focus_pane_*` 中移出（保留 `prefix+h/j/k/l`），并移除 `resize_pane_*` 中的 `alt+shift+方向键`。且所有 `[[keys.command]]` 必须写在 `[keys]` 裸键值对之后：

```toml
[keys]
# ... 其余键位保持不变 ...
focus_pane_left = "prefix+h"
focus_pane_down = "prefix+j"
focus_pane_up = "prefix+k"
focus_pane_right = "prefix+l"
# resize_pane_* 留空，统一由下方 [[keys.command]] 处理

# ── rodeo-splits.nvim 双向无缝导航与缩放（脚本由 setup() 自动安装到 ~/.local/bin）──
[[keys.command]]
key = "ctrl+h"
type = "shell"
command = "~/.local/bin/rodeo-nav.sh left"

[[keys.command]]
key = "ctrl+j"
type = "shell"
command = "~/.local/bin/rodeo-nav.sh down"

[[keys.command]]
key = "ctrl+k"
type = "shell"
command = "~/.local/bin/rodeo-nav.sh up"

[[keys.command]]
key = "ctrl+l"
type = "shell"
command = "~/.local/bin/rodeo-nav.sh right"

[[keys.command]]
key = "alt+shift+left"
type = "shell"
command = "~/.local/bin/rodeo-resize.sh left"

[[keys.command]]
key = "alt+shift+down"
type = "shell"
command = "~/.local/bin/rodeo-resize.sh down"

[[keys.command]]
key = "alt+shift+up"
type = "shell"
command = "~/.local/bin/rodeo-resize.sh up"

[[keys.command]]
key = "alt+shift+right"
type = "shell"
command = "~/.local/bin/rodeo-resize.sh right"
```

### 6.2 Neovim `lazy.nvim` 配置（与 `herdr-splits.nvim` 共存）

```lua
-- rodeo-splits.lua
return {
  dir = "~/Projects/NanoBoom/rodeo-splits.nvim",
  cond = vim.env.HERDR_ENV == "1"
    and (
      (vim.env.RODEO_CTL_SOCKET ~= nil and vim.env.RODEO_CTL_SOCKET ~= "")
      or (vim.env.HC_TERMINAL_ID ~= nil and vim.env.HC_TERMINAL_ID ~= "")
    ),
  event = "VeryLazy",
  config = function()
    require("rodeo-splits").setup({
      default_amount = 0.03,
      neovim_amount = 3,
      at_edge = "wrap",
      nav_at_edge = "wrap",
      unzoom_on_nav = true,
      cli_timeout_ms = 1000,
      nav_keys = { left = "<C-h>", down = "<C-j>", up = "<C-k>", right = "<C-l>" },
      resize_keys = {
        left = "<M-S-Left>",
        down = "<M-S-Down>",
        up = "<M-S-Up>",
        right = "<M-S-Right>",
      },
    })
  end,
  keys = {
    { "<C-h>", function() require("rodeo-splits").move_cursor_left() end, desc = "Navigate left" },
    { "<C-j>", function() require("rodeo-splits").move_cursor_down() end, desc = "Navigate down" },
    { "<C-k>", function() require("rodeo-splits").move_cursor_up() end, desc = "Navigate up" },
    { "<C-l>", function() require("rodeo-splits").move_cursor_right() end, desc = "Navigate right" },
    { "<M-S-Left>", function() require("rodeo-splits").resize_left() end, desc = "Resize left" },
    { "<M-S-Down>", function() require("rodeo-splits").resize_down() end, desc = "Resize down" },
    { "<M-S-Up>", function() require("rodeo-splits").resize_up() end, desc = "Resize up" },
    { "<M-S-Right>", function() require("rodeo-splits").resize_right() end, desc = "Resize right" },
  },
}
```

对应地，在现有的 [herdr-splits.lua](file:///Users/fanlz/.config/nvim/lua/plugins/herdr-splits.lua#L5) 中收紧 `cond`：

```lua
cond = vim.env.HERDR_ENV == "1"
  and (vim.env.RODEO_CTL_SOCKET == nil or vim.env.RODEO_CTL_SOCKET == ""),
```

---

## 7. 分阶段实施计划与 TDD 验证矩阵

### Phase 0：`rodeo` 最小补齐（3 处，约 20 行）
1. 为 `terminal_env::build_env` 注入默认 `HERDR_BIN_PATH`（先写/更新单测验证不被覆盖异常）。
2. 为 `App::active_env` 补充注入 `HERDR_BIN_PATH`、`RODEO_CTL_SOCKET`、`HC_SESSION`。
3. 为 `resolve_caller_pane` 增加 `HERDR_ACTIVE_PANE_ID` 回退（补充单元测试）。
4. 运行 `cargo test -p rodeo`、`cargo fmt --check`、`cargo clippy`，编译 release 并原子更新 `/Users/fanlz/.local/bin/rodeo`（保留 `.bak`）。

### Phase 1：`rodeo-splits.nvim` Lua 核心模块（TDD）
1. 搭建 `tests/minimal_init.lua` 与 `Makefile`。
2. 按无环依赖顺序逐模块「先测试后实现」：
   - `conf.lua` + `test_conf.lua`：键位转换（含 `<D-...>` 拒绝告警）、原子写入、幂等跳过、环境变量路径覆盖。
   - `config.lua` + `test_config.lua`：默认值、合并语义、`add_ignored_*` 去重、自定义键位发布。
   - `rodeo.lua` + `test_rodeo.lua`：会话隔离检测、bin 优先级、单次 `edges` 响应解析（含 `zoomed` 与异常 JSON）、超时保护。
   - `win.lua` + `test_win.lua`：满宽/高、位置判定、真浮窗、嵌入式浮窗祖先链（正常/环路/跨 tab）、sidebar、cmdwin。
   - `nav.lua` + `test_nav.lua`：本地移动、跨 pane、auto-unzoom on/off、`at_edge`（`wrap`/`stop`/`split`/fn）、`nav_at_edge`（`wrap`/`stop`）、count 前缀、cmdwin、嵌入浮窗不抢焦点。
   - `resize.lua` + `test_resize.lua`：4 方向 `+`/`-` 算符、满屏委托、sidebar 屏蔽、zoom 保护、count 倍增、嵌入浮窗保持焦点。
   - `init.lua` + `health.lua` + `plugin/rodeo-splits.lua`。

### Phase 2：POSIX `/bin/sh` 脚本与契约测试
1. 编写 `scripts/rodeo-nav.sh` 与 `scripts/rodeo-resize.sh`（严格零 `grep`/`sed`/`head`/`tail`）。
2. 编写 `tests/scripts_test.sh`（使用 `mktemp` 临时目录与 mock `rodeo`）：
   - 前台是 `nvim` / `vim` / `nvimdiff` → 正确转发 `send-keys`（不 unzoom、不调 focus/resize）。
   - 前台是非 vim（shell / 含 `nvim` 字符串的 cwd 或标题）→ 正确执行 focus/resize，不误判。
   - `zoomed: true` + `unzoom_on_nav=true` → 先 `zoom --off` 再重读 `edges` 后移动。
   - `zoomed: true` + `unzoom_on_nav=false` → 不 unzoom，跳过不可靠边缘检测。
   - 边缘 `nav_at_edge=wrap` vs `stop`。
   - 自定义 conf 键位、缺失 conf 使用默认值、紧凑与带空格 JSON 两种格式。
   - `process-info` 缺失 `pane_id` 时回退 `pane current --current`；`process-info` 失败时走非 vim 分支。
   - 在 `PATH` 仅保留最小目录（不含 `grep`/`sed`）的环境下仍可完整通过，证明零外部工具依赖。

### Phase 3：端到端实测清单
- 在隔离或真实 `rodeo` 会话内验证：
  - `shell | nvim` 与 `nvim | shell` 左右无缝切换与回绕。
  - `nvim` 内多 split 切换不触发 `rodeo`，不意外 unzoom。
  - `nvim` 与 `shell` 间缩放键调整分割线正常，且不误触 `bufferline` 等其他映射。
  - 浮窗（如 Telescope/Snacks）与嵌入式浮窗（如 Snacks explorer）行为符合矩阵。
  - 原版 `herdr` 会话内 `rodeo-splits.nvim` 完全不激活、`herdr-splits.nvim` 行为如常。
  - `:checkhealth rodeo-splits` 全绿并记录往返延迟基线（ms）。

### Phase 4（按需性能与能力演进）
- 若 Phase 3 实测发现按键延迟偏高，首要优化项为 [actions.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/actions.rs#L791-L803) 的 `run_shell_command`（当前每次使用 `/bin/sh -lc` 启动 login shell 加载完整 shell rc，可评估改为 `/bin/sh -c` 或新增专用非 login 执行模式）。
- 按需增加 `rodeo pane focus --pane <id>` 以实现 3+ pane 布局的精确首尾回绕。

---

## 8. 风险、权衡与已确认决策

1. **上游兼容性边界**：已确认**不修改** [actions.rs](file:///Users/fanlz/Projects/NanoBoom/rodeo/crates/rodeo/src/actions.rs#L797) 的 `/bin/sh -lc` 默认行为（保留上游 `type = "shell"` 语义）；`HERDR_BIN_PATH` / `RODEO_CTL_SOCKET` / `HC_SESSION` 均加 `machine.is_none()` 守卫，避免污染远程 SSH 机器。
2. **按键延迟风险（`run_shell_command` `-lc`）**：macOS 上若用户 `~/.zprofile`/`~/.zshrc` 较重，login shell 会增加按键延迟；后续若实测超过 80~100ms，应通过独立配置项或新能力优化，而不是改动上游默认行为。
3. **已确认决策**：
   - 默认缩放快捷键：`<M-S-Left/Down/Up/Right>`（`alt+shift+left/down/up/right`）。
   - Phase 0 同步落地上述 4 处上游安全补丁（含 `machine.is_none()` 守卫与 `pane focus --pane <id>`）并重编安装。
   - 不改动 `crates/hc/`、`app/docs.rs`、`actions.rs`、`rodeo::app::Options`。
