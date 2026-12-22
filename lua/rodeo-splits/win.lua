---Window geometry and classification utilities for Neovim splits.
---@class RodeoSplitsWin
local M = {}

local config = require('rodeo-splits.config')

---@param winid number|nil
---@return boolean
function M.is_floating(winid)
  return vim.api.nvim_win_get_config(winid or 0).relative ~= ''
end

---@param winid number|nil
---@return boolean
function M.is_full_width(winid)
  return vim.api.nvim_win_get_width(winid or 0) == vim.o.columns
end

---@param winid number|nil
---@return boolean
function M.is_full_height(winid)
  local target = winid or 0
  local height = vim.o.lines - vim.o.cmdheight
  local tabpages = #vim.api.nvim_list_tabpages()
  local wins = 0
  local tabpage = vim.api.nvim_win_get_tabpage(target)
  for _, listed_win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if not M.is_floating(listed_win) then
      wins = wins + 1
    end
  end

  if (vim.o.laststatus == 1 and wins > 1) or vim.o.laststatus > 1 then
    height = height - 1
  end
  if (vim.o.showtabline == 1 and tabpages > 1) or vim.o.showtabline == 2 then
    height = height - 1
  end

  return vim.api.nvim_win_get_height(target) == height
end

local function win_call(winid, callback)
  if winid == nil or winid == 0 or winid == vim.api.nvim_get_current_win() then
    return callback()
  end
  return vim.api.nvim_win_call(winid, callback)
end

---@param winid number|nil
---@return boolean
function M.at_left_edge(winid)
  return win_call(winid, function()
    return vim.fn.winnr() == vim.fn.winnr('h')
  end)
end

---@param winid number|nil
---@return boolean
function M.at_right_edge(winid)
  return win_call(winid, function()
    return vim.fn.winnr() == vim.fn.winnr('l')
  end)
end

---@param winid number|nil
---@return boolean
function M.at_top_edge(winid)
  return win_call(winid, function()
    return vim.fn.winnr() == vim.fn.winnr('k')
  end)
end

---@param winid number|nil
---@return boolean
function M.at_bottom_edge(winid)
  return win_call(winid, function()
    return vim.fn.winnr() == vim.fn.winnr('j')
  end)
end

---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@param winid number|nil
---@return '"start"'|'"middle"'|'"last"'
function M.win_position(direction, winid)
  if direction == 'left' or direction == 'right' then
    if M.at_left_edge(winid) then
      return 'start'
    end
    if M.at_right_edge(winid) then
      return 'last'
    end
    return 'middle'
  end
  if M.at_top_edge(winid) then
    return 'start'
  end
  if M.at_bottom_edge(winid) then
    return 'last'
  end
  return 'middle'
end

---@param winid number|nil
---@return boolean
function M.is_ignored_win(winid)
  local bufnr = vim.api.nvim_win_get_buf(winid or 0)
  return vim.tbl_contains(config.ignored_buftypes, vim.bo[bufnr].buftype)
    or vim.tbl_contains(config.ignored_filetypes, vim.bo[bufnr].filetype)
end

---@param winid number|nil
---@return boolean
function M.is_ignored_or_preview(winid)
  if M.is_ignored_win(winid) then
    return true
  end
  if config.ignore_previewwindows then
    local target = (winid == nil or winid == 0) and vim.api.nvim_get_current_win() or winid
    local ok, pw = pcall(vim.api.nvim_get_option_value, 'previewwindow', { win = target })
    if ok and pw then
      return true
    end
  end
  return false
end

---Embedded floats (e.g. snacks explorer float mode) have zindex < floating_zindex_max.
---@param winid number|nil
---@return boolean
function M.is_embedded_floating_window(winid)
  if not M.is_floating(winid) then
    return false
  end
  local cfg = vim.api.nvim_win_get_config(winid or 0)
  local threshold = config.floating_zindex_max or 50
  return cfg.zindex ~= nil and cfg.zindex < threshold
end

---Walk `relative == 'win'` ancestry within the same tab to find the owning normal split.
---Returns nil on cycles, cross-tab links, or editor-relative floats.
---@param winid number|nil
---@return number|nil
function M.resolve_embedded_parent(winid)
  local current = (winid == nil or winid == 0) and vim.api.nvim_get_current_win() or winid
  local eok, embedded = pcall(M.is_embedded_floating_window, current)
  if not eok or not embedded then
    return nil
  end
  local tok, tabpage = pcall(vim.api.nvim_win_get_tabpage, current)
  if not tok then
    return nil
  end

  local visited = {}
  while true do
    if visited[current] then
      return nil
    end
    visited[current] = true
    local cok, cfg = pcall(vim.api.nvim_win_get_config, current)
    if not cok or type(cfg) ~= 'table' then
      return nil
    end
    if cfg.relative == '' then
      return current
    end
    if cfg.relative ~= 'win' or type(cfg.win) ~= 'number' or cfg.win <= 0 then
      return nil
    end
    local parent = cfg.win
    local vok, valid = pcall(vim.api.nvim_win_is_valid, parent)
    if not vok or not valid then
      return nil
    end
    local ptok, parent_tab = pcall(vim.api.nvim_win_get_tabpage, parent)
    if not ptok or parent_tab ~= tabpage then
      return nil
    end
    current = parent
  end
end

---@return boolean
function M.is_command_line_window()
  return vim.fn.getcmdwintype() ~= ''
end

M.dir_keys = { left = 'h', right = 'l', up = 'k', down = 'j' }
M.dir_keys_reverse = { left = 'l', right = 'h', up = 'j', down = 'k' }
M.reverse_direction = { left = 'right', right = 'left', up = 'down', down = 'up' }

return M
