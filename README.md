# rodeo-splits.nvim

Seamless navigation and resizing between Neovim splits and `rodeo` panes, with zero plugin-manager overhead, pure POSIX `/bin/sh` helper scripts (zero external forks), single-call `pane edges --current` state lookup, and clean coexistence with `herdr-splits.nvim` and `smart-splits.nvim`.

## Requirements

- Neovim >= 0.10
- `rodeo` with `HERDR_BIN_PATH`, `RODEO_CTL_SOCKET`, `HERDR_ACTIVE_PANE_ID` fallback, and `pane focus --pane <id>` support

## Installation

### 1. Neovim (`lazy.nvim`)

`setup()` automatically copies `rodeo-nav.sh` and `rodeo-resize.sh` into `~/.local/bin` (mode `0755`, idempotent). You can also add a `build` hook or run `make install` manually.

```lua
{
  "NanoBoom/rodeo-splits.nvim",
  -- For local development:
  -- dir = vim.fn.expand("~/Projects/NanoBoom/rodeo-splits.nvim"),
  cond = vim.env.HERDR_ENV == "1"
    and (
      (vim.env.RODEO_CTL_SOCKET ~= nil and vim.env.RODEO_CTL_SOCKET ~= "")
      or (vim.env.HC_TERMINAL_ID ~= nil and vim.env.HC_TERMINAL_ID ~= "")
    ),
  event = "VeryLazy",
  build = ':lua require("rodeo-splits").install_scripts()',
  config = function()
    require("rodeo-splits").setup({
      default_amount = 0.03,
      neovim_amount = 3,
      at_edge = "wrap",
      nav_at_edge = "wrap",
      unzoom_on_nav = true,
      cli_timeout_ms = 1000,
      auto_install_scripts = true,
      scripts_dir = nil, -- defaults to RODEO_SPLITS_BIN_DIR or ~/.local/bin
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

If you also use `herdr-splits.nvim`, restrict its `cond` so the two never conflict:

```lua
cond = vim.env.HERDR_ENV == "1"
  and (vim.env.RODEO_CTL_SOCKET == nil or vim.env.RODEO_CTL_SOCKET == ""),
```

### 2. `~/.config/rodeo/config.toml`

Move direct `ctrl+h/j/k/l` out of `focus_pane_*` (keep `prefix+h/j/k/l`), remove `resize_pane_*` direct chords, and add `[[keys.command]]` entries after the bare `[keys]` keys (no machine-specific paths needed):

```toml
[keys]
focus_pane_left = "prefix+h"
focus_pane_down = "prefix+j"
focus_pane_up = "prefix+k"
focus_pane_right = "prefix+l"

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

## Diagnostics & Tests

- Inside Neovim: `:checkhealth rodeo-splits`
- Run test suite: `make test`
- Design doc: [docs/design.md](docs/design.md)
