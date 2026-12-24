---rodeo CLI wrapper. All subprocess calls go through this module.
---@class RodeoSplitsClient
local M = {}

local config = require('rodeo-splits.config')

local exec_override = nil
local osc_override = nil

---Test hook to override subprocess execution. Pass nil to restore default.
---@param fn fun(args: string[]): (string|nil, string|nil, number)|nil
function M._set_exec(fn)
  exec_override = fn
end

---Test hook to override OSC sequence output. Pass nil to restore default.
---@param fn fun(seq: string): boolean|nil
function M._set_osc(fn)
  osc_override = fn
end

---Resolve the rodeo binary path.
---Precedence: config.rodeo_bin > RODEO_BIN_PATH > HERDR_BIN_PATH > 'rodeo'.
---@return string
function M.rodeo_bin()
  if config.rodeo_bin and config.rodeo_bin ~= '' then
    return config.rodeo_bin
  end
  if vim.env.RODEO_BIN_PATH and vim.env.RODEO_BIN_PATH ~= '' then
    return vim.env.RODEO_BIN_PATH
  end
  if vim.env.HERDR_BIN_PATH and vim.env.HERDR_BIN_PATH ~= '' then
    return vim.env.HERDR_BIN_PATH
  end
  return 'rodeo'
end

local function has_rodeo_marker()
  if vim.env.RODEO_CTL_SOCKET ~= nil and vim.env.RODEO_CTL_SOCKET ~= '' then
    return true
  end
  if vim.env.HC_TERMINAL_ID ~= nil and vim.env.HC_TERMINAL_ID ~= '' then
    return true
  end
  local bin = vim.env.HERDR_BIN_PATH
  if type(bin) == 'string' and bin ~= '' then
    local base = vim.fn.fnamemodify(bin, ':t')
    if base == 'rodeo' then
      return true
    end
  end
  return false
end

---Check if Neovim is running inside a rodeo session (isolated from plain herdr).
---Supports panes spawned both by live TUI (RODEO_CTL_SOCKET) and headless CLI (HC_TERMINAL_ID).
---@return boolean
function M.is_in_session()
  return vim.env.HERDR_ENV == '1'
    and vim.env.HERDR_PANE_ID ~= nil
    and vim.env.HERDR_PANE_ID ~= ''
    and has_rodeo_marker()
end

---Get the current rodeo pane ID when inside a session.
---@return string|nil
function M.current_pane_id()
  if not M.is_in_session() then
    return nil
  end
  return vim.env.HERDR_PANE_ID
end

---Run a rodeo CLI command with timeout protection.
---@param args string[]
---@return string|nil stdout, string|nil stderr, number code
local function rodeo_exec(args)
  if exec_override then
    return exec_override(args)
  end
  local cmd = vim.list_extend({ M.rodeo_bin() }, args, 1, #args)
  local ok, obj = pcall(vim.system, cmd, { text = true, timeout = config.cli_timeout_ms or 1000 })
  if not ok or not obj then
    return nil, tostring(obj), -1
  end
  local wok, res = pcall(obj.wait, obj)
  if not wok or not res then
    return nil, tostring(res), -1
  end
  return res.stdout, res.stderr, res.code
end

---Single-call pane state fetch using `rodeo pane edges --current`.
---Returns `{ pane_id, edges = { left, right, up, down }, zoomed, panes }` or nil.
---@return table|nil
function M.get_pane_state()
  if not M.is_in_session() then
    return nil
  end
  local stdout, _, code = rodeo_exec({ 'pane', 'edges', '--current' })
  if code ~= 0 or type(stdout) ~= 'string' or stdout == '' then
    return nil
  end
  local ok, data = pcall(vim.json.decode, stdout)
  if
    not ok
    or type(data) ~= 'table'
    or type(data.result) ~= 'table'
    or type(data.result.edges) ~= 'table'
  then
    return nil
  end
  local e = data.result.edges
  local layout = type(e.layout) == 'table' and e.layout or {}
  local panes = type(layout.panes) == 'table' and layout.panes or {}
  return {
    pane_id = type(e.pane_id) == 'string' and e.pane_id or M.current_pane_id(),
    edges = {
      left = e.left == true,
      right = e.right == true,
      up = e.up == true,
      down = e.down == true,
    },
    zoomed = layout.zoomed == true,
    panes = panes,
  }
end

local function overlaps(a1, a2, b1, b2)
  return a1 < b2 and b1 < a2
end

---Find the farthest pane on the opposite side of `direction` for exact 3+ pane wrap-around.
---Prefers panes overlapping on the perpendicular axis; returns nil if no candidate exists.
---@param state table|nil
---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@return string|nil
function M.find_wrap_pane(state, direction)
  if type(state) ~= 'table' or type(state.panes) ~= 'table' then
    return nil
  end
  local cur_id = state.pane_id
  local cur_rect = nil
  for _, p in ipairs(state.panes) do
    if type(p) == 'table' and p.pane_id == cur_id and type(p.rect) == 'table' then
      cur_rect = p.rect
      break
    end
  end
  if not cur_rect then
    return nil
  end

  local is_horiz = direction == 'left' or direction == 'right'
  local want_max = direction == 'left' or direction == 'up'

  local best_id, best_overlap, best_coord = nil, false, nil
  for _, p in ipairs(state.panes) do
    if type(p) == 'table' and p.pane_id ~= cur_id and type(p.rect) == 'table' then
      local r = p.rect
      local overlap = is_horiz
          and overlaps(cur_rect.y, cur_rect.y + cur_rect.height, r.y, r.y + r.height)
        or overlaps(cur_rect.x, cur_rect.x + cur_rect.width, r.x, r.x + r.width)
      local coord = is_horiz and r.x or r.y
      if type(coord) == 'number' then
        local better = false
        if best_id == nil then
          better = true
        elseif overlap and not best_overlap then
          better = true
        elseif overlap == best_overlap then
          better = want_max and (coord > best_coord) or (coord < best_coord)
        end
        if better then
          best_id = p.pane_id
          best_overlap = overlap
          best_coord = coord
        end
      end
    end
  end
  return best_id
end

---Resolve active transport mode: 'cli' or 'osc'.
---@return 'cli'|'osc'
function M.transport()
  if config.transport == 'cli' then
    return 'cli'
  end
  if config.transport == 'osc' then
    return 'osc'
  end
  if vim.env.RODEO_CTL_SOCKET ~= nil and vim.env.RODEO_CTL_SOCKET ~= '' then
    return 'cli'
  end
  if M.is_in_session() then
    return 'osc'
  end
  return 'cli'
end

---Emit an OSC escape sequence to the host terminal.
---@param seq string
---@return boolean
function M.send_osc(seq)
  if osc_override then
    return osc_override(seq) ~= false
  end
  if type(vim.api.nvim_ui_send) == 'function' then
    local ok = pcall(vim.api.nvim_ui_send, seq)
    if ok then
      return true
    end
  end
  local tty = io.open('/dev/tty', 'wb')
  if tty then
    local wok = pcall(function()
      tty:write(seq)
      tty:flush()
    end)
    pcall(tty.close, tty)
    if wok then
      return true
    end
  end
  local cok = pcall(vim.fn.chansend, vim.v.stderr, seq)
  return cok
end

---Focus a rodeo pane in the given direction relative to current pane.
---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@return boolean
function M.focus_pane(direction)
  if not M.is_in_session() then
    return false
  end
  if M.transport() == 'osc' then
    return M.send_osc('\27]7578;rodeo;focus;' .. direction .. '\7')
  end
  local _, _, code = rodeo_exec({ 'pane', 'focus', '--direction', direction, '--current' })
  return code == 0
end

---Directly focus a specific rodeo pane ID (used for exact 3+ pane wrap-around).
---@param pane_id string
---@return boolean
function M.focus_pane_id(pane_id)
  if not M.is_in_session() or type(pane_id) ~= 'string' or pane_id == '' then
    return false
  end
  local _, _, code = rodeo_exec({ 'pane', 'focus', '--pane', pane_id })
  return code == 0
end

---Turn off zoom on the current rodeo pane.
---@return boolean
function M.unzoom()
  if not M.is_in_session() then
    return false
  end
  if M.transport() == 'osc' then
    return M.send_osc('\27]7578;rodeo;unzoom\7')
  end
  local _, _, code = rodeo_exec({ 'pane', 'zoom', '--off', '--current' })
  return code == 0
end

---Resize the current rodeo pane in the given direction by ratio amount.
---@param direction '"left"'|'"right"'|'"up"'|'"down"'
---@param amount number
---@return boolean
function M.resize_pane(direction, amount)
  if not M.is_in_session() then
    return false
  end
  local amount_str = string.format('%.4f', amount)
  if M.transport() == 'osc' then
    return M.send_osc('\27]7578;rodeo;resize;' .. direction .. ';' .. amount_str .. '\7')
  end
  local _, _, code = rodeo_exec({
    'pane',
    'resize',
    '--direction',
    direction,
    '--amount',
    amount_str,
    '--current',
  })
  return code == 0
end

---@return boolean
function M.unzoom_enabled()
  return config.unzoom_on_nav ~= false
end

---@return '"wrap"'|'"stop"'
function M.nav_at_edge()
  return config.nav_at_edge == 'stop' and 'stop' or 'wrap'
end

return M
