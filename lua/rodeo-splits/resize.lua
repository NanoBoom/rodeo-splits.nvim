---Resize state machine: position-aware Neovim resize <-> rodeo pane resize.
---@class RodeoSplitsResize
local M = {}

local config = require('rodeo-splits.config')
local rodeo = require('rodeo-splits.rodeo')
local win = require('rodeo-splits.win')

M.is_resizing = false

local function compute_vertical(direction, winid)
  local pos = win.win_position(direction, winid)
  if pos == 'start' or pos == 'middle' then
    return direction == 'down' and '+' or '-'
  end
  return direction == 'down' and '-' or '+'
end

local function compute_horizontal(direction, winid)
  local pos = win.win_position(direction, winid)
  if pos == 'start' or pos == 'middle' then
    return direction == 'right' and '+' or '-'
  end
  return direction == 'right' and '-' or '+'
end

---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@param amount number|nil
function M.resize(direction, amount)
  local count = vim.v.count1
  local has_explicit = amount ~= nil

  local current_win = vim.api.nvim_get_current_win()
  local embedded = win.is_embedded_floating_window()
  local geometry_win = current_win
  if embedded then
    geometry_win = win.resolve_embedded_parent(current_win)
    if not geometry_win then
      return
    end
  end

  if win.is_floating() and not embedded then
    local ratio = has_explicit and amount or (count * config.default_amount)
    rodeo.resize_pane(direction, ratio)
    return
  end

  local is_horiz = direction == 'left' or direction == 'right'
  local delegate = false
  if rodeo.is_in_session() then
    if is_horiz then
      delegate = win.is_full_width(geometry_win)
        and win.at_left_edge(geometry_win)
        and win.at_right_edge(geometry_win)
    else
      delegate = win.is_full_height(geometry_win)
        and win.at_top_edge(geometry_win)
        and win.at_bottom_edge(geometry_win)
    end
  end

  local in_sidebar = not embedded and win.is_ignored_or_preview()
  if delegate and in_sidebar and not win.is_command_line_window() then
    delegate = false
  end

  if delegate and rodeo.transport() ~= 'osc' then
    local state = rodeo.get_pane_state()
    if state and state.zoomed then
      delegate = false
    end
  end

  if delegate then
    local ratio = (has_explicit and amount < 1) and amount or (count * config.default_amount)
    rodeo.resize_pane(direction, ratio)
    return
  end

  local cells = has_explicit and math.floor(amount) or (count * config.neovim_amount)
  if cells <= 0 then
    cells = 1
  end

  local op = is_horiz and compute_horizontal(direction, geometry_win)
    or compute_vertical(direction, geometry_win)
  local command = is_horiz and ('vertical resize ' .. op .. cells) or ('resize ' .. op .. cells)
  if geometry_win == current_win then
    pcall(vim.cmd, command)
  else
    pcall(vim.api.nvim_win_call, geometry_win, function()
      vim.cmd(command)
    end)
  end
end

return M
