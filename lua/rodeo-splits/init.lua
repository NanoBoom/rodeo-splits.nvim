---rodeo-splits.nvim — Seamless navigation and resizing between Neovim splits and rodeo panes.
local conf = require('rodeo-splits.conf')
local config = require('rodeo-splits.config')
local nav = require('rodeo-splits.nav')
local resize_mod = require('rodeo-splits.resize')

local M = {}

---@param opts table|nil
function M.setup(opts)
  config.setup(opts)
end

---Install helper scripts into `dest_dir` (defaults to `config.scripts_dir` / `~/.local/bin`).
---@param dest_dir string|nil
---@return boolean ok, string|nil err
function M.install_scripts(dest_dir)
  return conf.install_scripts(dest_dir or config.scripts_dir)
end

local function with_resize(dir, amount)
  local eventignore_orig = vim.o.eventignore
  vim.o.eventignore = table.concat(config.ignored_events, ',')
  resize_mod.is_resizing = true
  local cur_win = vim.api.nvim_get_current_win()
  local ok, err = pcall(resize_mod.resize, dir, amount)
  if not ok then
    vim.notify('rodeo-splits: resize_' .. dir .. ' failed: ' .. tostring(err), vim.log.levels.ERROR)
  end
  pcall(vim.api.nvim_set_current_win, cur_win)
  resize_mod.is_resizing = false
  vim.o.eventignore = eventignore_orig
end

local function with_nav(dir, opts)
  resize_mod.is_resizing = false
  local ok, err = pcall(nav.move_cursor, dir, opts)
  if not ok then
    vim.notify('rodeo-splits: move_cursor_' .. dir .. ' failed: ' .. tostring(err), vim.log.levels.ERROR)
  end
end

function M.resize_left(amount)
  with_resize('left', amount)
end
function M.resize_down(amount)
  with_resize('down', amount)
end
function M.resize_up(amount)
  with_resize('up', amount)
end
function M.resize_right(amount)
  with_resize('right', amount)
end

function M.move_cursor_left(opts)
  with_nav('left', opts)
end
function M.move_cursor_down(opts)
  with_nav('down', opts)
end
function M.move_cursor_up(opts)
  with_nav('up', opts)
end
function M.move_cursor_right(opts)
  with_nav('right', opts)
end

---@param name string
---@return boolean
function M.add_ignored_filetype(name)
  for _, v in ipairs(config.ignored_filetypes) do
    if v == name then
      return false
    end
  end
  table.insert(config.ignored_filetypes, name)
  return true
end

---@param name string
---@return boolean
function M.add_ignored_buftype(name)
  for _, v in ipairs(config.ignored_buftypes) do
    if v == name then
      return false
    end
  end
  table.insert(config.ignored_buftypes, name)
  return true
end

return M
