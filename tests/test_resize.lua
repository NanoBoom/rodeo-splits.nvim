local config = require('rodeo-splits.config')
local resize = require('rodeo-splits.resize')
local rodeo = require('rodeo-splits.rodeo')

local function with_rodeo_env(fn)
  local saved = {
    RODEO_CTL_SOCKET = vim.env.RODEO_CTL_SOCKET,
    HERDR_ENV = vim.env.HERDR_ENV,
    HERDR_PANE_ID = vim.env.HERDR_PANE_ID,
  }
  vim.env.RODEO_CTL_SOCKET = '/tmp/rodeo.sock'
  vim.env.HERDR_ENV = '1'
  vim.env.HERDR_PANE_ID = 'p1'
  config.default_amount = 0.03
  config.neovim_amount = 3
  local ok, err = xpcall(fn, debug.traceback)
  for k, v in pairs(saved) do
    vim.env[k] = v
  end
  rodeo._set_exec(nil)
  if not ok then
    error(err, 2)
  end
end

T.test('full-width single window delegates horizontal resize to rodeo when not zoomed', function()
  with_rodeo_env(function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      if args[2] == 'edges' then
        return vim.json.encode({
          result = {
            edges = {
              pane_id = 'p1',
              left = true,
              right = false,
              up = true,
              down = true,
              layout = { zoomed = false, panes = {} },
            },
          },
        }), '', 0
      end
      return '{}', '', 0
    end)
    vim.cmd('only!')
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.bo[b].buftype = ''
    vim.bo[b].filetype = 'lua'
    resize.resize('right')
    T.eq(calls[1], { 'pane', 'edges', '--current' })
    T.eq(calls[2], { 'pane', 'resize', '--direction', 'right', '--amount', '0.0300', '--current' })
  end)
end)

T.test('zoomed pane skips delegating resize to rodeo', function()
  with_rodeo_env(function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      return vim.json.encode({
        result = {
          edges = {
            pane_id = 'p1',
            left = true,
            right = true,
            up = true,
            down = true,
            layout = { zoomed = true, panes = {} },
          },
        },
      }), '', 0
    end)
    vim.cmd('only!')
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.bo[b].buftype = ''
    vim.bo[b].filetype = 'lua'
    resize.resize('right')
    T.eq(#calls, 1)
    T.eq(calls[1], { 'pane', 'edges', '--current' })
  end)
end)

T.test('sidebar window does not delegate resize to rodeo', function()
  with_rodeo_env(function()
    local calls = 0
    rodeo._set_exec(function()
      calls = calls + 1
      return '{}', '', 0
    end)
    vim.cmd('only!')
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.bo[b].buftype = ''
    vim.bo[b].filetype = 'neo-tree'
    resize.resize('right')
    T.eq(calls, 0)
    vim.bo[b].filetype = ''
  end)
end)

T.test('local vsplit resize adjusts width natively without calling rodeo', function()
  with_rodeo_env(function()
    local calls = 0
    rodeo._set_exec(function()
      calls = calls + 1
      return '{}', '', 0
    end)
    vim.cmd('only!')
    vim.cmd('vsplit')
    vim.cmd('wincmd h')
    local before = vim.api.nvim_win_get_width(0)
    resize.resize('right')
    local after = vim.api.nvim_win_get_width(0)
    T.eq(calls, 0)
    T.ok(after > before, ('expected width to grow: %d -> %d'):format(before, after))
    vim.cmd('only!')
  end)
end)

T.test('remote osc full-width resize emits OSC 7578 with zero CLI calls', function()
  local saved = {
    RODEO_CTL_SOCKET = vim.env.RODEO_CTL_SOCKET,
    HC_TERMINAL_ID = vim.env.HC_TERMINAL_ID,
    HERDR_ENV = vim.env.HERDR_ENV,
    HERDR_PANE_ID = vim.env.HERDR_PANE_ID,
  }
  vim.env.RODEO_CTL_SOCKET = nil
  vim.env.HC_TERMINAL_ID = 't1'
  vim.env.HERDR_ENV = '1'
  vim.env.HERDR_PANE_ID = 'p1'
  config.transport = 'auto'
  config.default_amount = 0.03
  local sent, exec_calls = {}, 0
  rodeo._set_exec(function()
    exec_calls = exec_calls + 1
    return '{}', '', 0
  end)
  rodeo._set_osc(function(seq)
    sent[#sent + 1] = seq
    return true
  end)
  local ok, err = xpcall(function()
    vim.cmd('only!')
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.bo[b].buftype = ''
    vim.bo[b].filetype = 'lua'
    resize.resize('right')
  end, debug.traceback)
  for k, v in pairs(saved) do
    vim.env[k] = v
  end
  config.transport = 'auto'
  rodeo._set_exec(nil)
  rodeo._set_osc(nil)
  if not ok then
    error(err, 2)
  end
  T.eq(exec_calls, 0)
  T.eq(sent, { '\27]7578;rodeo;resize;right;0.0300\7' })
end)

T.summary()
