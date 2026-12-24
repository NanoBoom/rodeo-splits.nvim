---@class RodeoSplitsConfig
---@field default_amount number
---@field neovim_amount number
---@field at_edge 'wrap'|'stop'|'split'|function
---@field nav_at_edge 'wrap'|'stop'
---@field unzoom_on_nav boolean
---@field cli_timeout_ms number
---@field transport 'auto'|'cli'|'osc'
---@field nav_keys table<string,string>
---@field resize_keys table<string,string>
---@field ignored_buftypes string[]
---@field ignored_filetypes string[]
---@field move_cursor_same_row boolean
---@field rodeo_bin string|nil
---@field auto_install_scripts boolean
---@field scripts_dir string|nil
---@field ignored_events string[]
---@field floating_zindex_max number
---@field ignore_previewwindows boolean

local conf = require('rodeo-splits.conf')

local managed_defaults = {
  nav_keys = { left = 'ctrl+h', down = 'ctrl+j', up = 'ctrl+k', right = 'ctrl+l' },
  resize_keys = {
    left = 'alt+shift+left',
    down = 'alt+shift+down',
    up = 'alt+shift+up',
    right = 'alt+shift+right',
  },
  unzoom_on_nav = true,
  nav_at_edge = 'wrap',
}

local non_managed_defaults = {
  default_amount = 0.03,
  neovim_amount = 3,
  at_edge = 'wrap',
  cli_timeout_ms = 1000,
  transport = 'auto',
  ignored_buftypes = { 'nofile', 'quickfix', 'prompt', 'help', 'terminal' },
  ignored_filetypes = {
    'NvimTree',
    'neo-tree',
    'snacks_dashboard',
    'snacks_explorer',
    'snacks_picker',
    'dadbod-ui',
    'dbout',
    'aerial',
    'Outline',
    'Trouble',
    'quickfix',
  },
  move_cursor_same_row = false,
  rodeo_bin = nil,
  auto_install_scripts = true,
  scripts_dir = nil,
  ignored_events = { 'BufEnter', 'WinEnter' },
  floating_zindex_max = 50,
  ignore_previewwindows = false,
}

local M = vim.deepcopy(non_managed_defaults)
M.nav_keys = vim.deepcopy(managed_defaults.nav_keys)
M.resize_keys = vim.deepcopy(managed_defaults.resize_keys)
M.unzoom_on_nav = managed_defaults.unzoom_on_nav
M.nav_at_edge = managed_defaults.nav_at_edge

local function translate_key_map(defaults, overrides)
  local out = vim.deepcopy(defaults)
  if type(overrides) == 'table' then
    for dir, key in pairs(overrides) do
      if out[dir] ~= nil then
        local translated = conf.to_rodeo(key)
        if translated then
          out[dir] = translated
        end
      end
    end
  end
  return out
end

---Apply user options and atomically publish managed settings to rodeo-splits.conf.
---@param opts table|nil
function M.setup(opts)
  opts = opts or {}

  local resolved = {
    nav_keys = translate_key_map(managed_defaults.nav_keys, opts.nav_keys),
    resize_keys = translate_key_map(managed_defaults.resize_keys, opts.resize_keys),
    unzoom_on_nav = opts.unzoom_on_nav ~= false,
    nav_at_edge = opts.nav_at_edge == 'stop' and 'stop' or 'wrap',
  }

  M.nav_keys = resolved.nav_keys
  M.resize_keys = resolved.resize_keys
  M.unzoom_on_nav = resolved.unzoom_on_nav
  M.nav_at_edge = resolved.nav_at_edge

  for k, default_val in pairs(non_managed_defaults) do
    local v = opts[k]
    if v ~= nil then
      M[k] = type(v) == 'table' and vim.deepcopy(v) or v
    else
      M[k] = type(default_val) == 'table' and vim.deepcopy(default_val) or default_val
    end
  end
  -- Allow explicit nil override for rodeo_bin / scripts_dir
  if opts.rodeo_bin == nil then
    M.rodeo_bin = nil
  end
  if opts.scripts_dir == nil then
    M.scripts_dir = nil
  end

  pcall(conf.write, resolved)
  if M.auto_install_scripts ~= false then
    pcall(conf.install_scripts, M.scripts_dir)
  end
end

return M
