---Navigation state machine: Neovim splits <-> rodeo panes.
---@class RodeoSplitsNav
local M = {}

local config = require('rodeo-splits.config')
local rodeo = require('rodeo-splits.rodeo')
local win = require('rodeo-splits.win')

local function is_sidebar()
  return win.is_ignored_or_preview() or win.is_embedded_floating_window()
end

local function split_edge(direction)
  if direction == 'left' or direction == 'right' then
    vim.cmd('vsp')
  else
    vim.cmd('sp')
  end
end

local function call_in_window(winid, callback)
  if winid == vim.api.nvim_get_current_win() then
    return callback()
  end
  local ok, result = pcall(vim.api.nvim_win_call, winid, callback)
  if ok then
    return result
  end
end

local function layout_winnrs(winid, key, count)
  local result = call_in_window(winid, function()
    local current = vim.fn.winnr()
    return {
      target = vim.fn.winnr(count .. key),
      previous = count > 1 and vim.fn.winnr((count - 1) .. key) or current,
      current = current,
    }
  end)
  if result then
    return result.target, result.previous, result.current
  end
end

local function wrap_across_rodeo(state, direction)
  local target_id = rodeo.find_wrap_pane(state, direction)
  if target_id then
    return rodeo.focus_pane_id(target_id)
  end
  local opp = win.reverse_direction[direction]
  if state and state.edges and state.edges[opp] == false then
    return rodeo.focus_pane(opp)
  end
  return false
end

---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@param opts table|nil { same_row: boolean|nil, at_edge: string|function|nil }
function M.move_cursor(direction, opts)
  local same_row = config.move_cursor_same_row
  local at_edge_behavior = config.at_edge

  if type(opts) == 'table' then
    if opts.same_row ~= nil then
      same_row = opts.same_row
    end
    if opts.at_edge ~= nil then
      at_edge_behavior = opts.at_edge
    end
  end

  local embedded = win.is_embedded_floating_window()
  if win.is_floating() and not embedded then
    rodeo.focus_pane(direction)
    return
  end

  local dir_key = win.dir_keys[direction]
  local offset = vim.fn.winline() + vim.api.nvim_win_get_position(0)[1]
  local prev_win = vim.api.nvim_get_current_win()
  local geometry_win = prev_win
  if embedded then
    geometry_win = win.resolve_embedded_parent(prev_win)
    if not geometry_win then
      return
    end
  end

  local count = vim.v.count1
  local target_winnr, previous_winnr, current_winnr = layout_winnrs(geometry_win, dir_key, count)
  if not target_winnr then
    return
  end
  local will_wrap = count > 1 and (target_winnr == previous_winnr) or (target_winnr == current_winnr)

  local function restore_same_row()
    if (direction == 'left' or direction == 'right') and same_row then
      local row = offset - vim.api.nvim_win_get_position(0)[1]
      if row > 0 then
        vim.cmd('normal! ' .. row .. 'H')
      end
    end
  end

  local function move_local(key, move_count)
    if not embedded then
      local before = vim.api.nvim_get_current_win()
      vim.cmd(move_count .. 'wincmd ' .. key)
      return vim.api.nvim_get_current_win() ~= before
    end
    local target = call_in_window(geometry_win, function()
      return vim.fn.win_getid(vim.fn.winnr(move_count .. key))
    end)
    if not target or target == geometry_win then
      return false
    end
    local ok = pcall(vim.api.nvim_set_current_win, target)
    return ok and vim.api.nvim_get_current_win() == target
  end

  local function wrap_local()
    return move_local(win.dir_keys_reverse[direction], 1)
  end

  -- Command-line window (q:, q/, q?): never run wincmd (raises E11).
  if win.is_command_line_window() then
    if will_wrap and rodeo.is_in_session() then
      if rodeo.transport() == 'osc' then
        rodeo.focus_pane(direction)
        return
      end
      local state = rodeo.get_pane_state()
      if state and state.edges then
        if state.edges[direction] == false then
          rodeo.focus_pane(direction)
        elseif state.edges[direction] == true and rodeo.nav_at_edge() ~= 'stop' then
          wrap_across_rodeo(state, direction)
        end
      end
    end
    return
  end

  if move_local(dir_key, count) then
    restore_same_row()
    return
  end

  local function apply_at_edge(state)
    local sidebar = is_sidebar()
    if type(at_edge_behavior) == 'function' then
      at_edge_behavior({
        direction = direction,
        split = function()
          split_edge(direction)
        end,
        is_sidebar = sidebar,
        wrap = wrap_local,
      })
    elseif at_edge_behavior == 'stop' then
      return
    elseif at_edge_behavior == 'split' then
      if not sidebar then
        split_edge(direction)
      end
    elseif will_wrap and count == 1 then
      if state and rodeo.nav_at_edge() ~= 'stop' and wrap_across_rodeo(state, direction) then
        return
      end
      wrap_local()
    end
  end

  if not rodeo.is_in_session() then
    if will_wrap and count == 1 then
      apply_at_edge(nil)
    end
    return
  end

  if rodeo.transport() == 'osc' then
    if at_edge_behavior == 'wrap' and #vim.api.nvim_tabpage_list_wins(0) == 1 then
      rodeo.focus_pane(direction)
      return
    end
    local state = rodeo.get_pane_state()
    if state and type(state.panes) == 'table' and #state.panes == 1 then
      apply_at_edge(nil)
    else
      rodeo.focus_pane(direction)
    end
    return
  end

  -- Single CLI round-trip gets edges, zoomed state, and pane rects together.
  local state = rodeo.get_pane_state()
  if not state then
    if will_wrap and count == 1 then
      wrap_local()
    end
    return
  end

  if state.zoomed and rodeo.unzoom_enabled() then
    rodeo.unzoom()
    if embedded then
      geometry_win = win.resolve_embedded_parent(prev_win)
      if not geometry_win then
        return
      end
    end
    if move_local(dir_key, 1) then
      restore_same_row()
      return
    end
    state = rodeo.get_pane_state()
    if not state then
      if will_wrap and count == 1 then
        wrap_local()
      end
      return
    end
  end

  if state.edges[direction] == false then
    if not rodeo.focus_pane(direction) and will_wrap and count == 1 then
      wrap_local()
    end
    return
  end

  apply_at_edge(state)
end

return M
