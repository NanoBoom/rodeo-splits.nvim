local config = require('rodeo-splits.config')
local nav = require('rodeo-splits.nav')
local rodeo = require('rodeo-splits.rodeo')

vim.o.splitright = true

local function with_rodeo_env(fn)
  local saved = {
    RODEO_CTL_SOCKET = vim.env.RODEO_CTL_SOCKET,
    HERDR_ENV = vim.env.HERDR_ENV,
    HERDR_PANE_ID = vim.env.HERDR_PANE_ID,
  }
  vim.env.RODEO_CTL_SOCKET = '/tmp/rodeo.sock'
  vim.env.HERDR_ENV = '1'
  vim.env.HERDR_PANE_ID = 'p3'
  config.unzoom_on_nav = true
  config.nav_at_edge = 'wrap'
  config.at_edge = 'wrap'
  local ok, err = xpcall(fn, debug.traceback)
  for k, v in pairs(saved) do
    vim.env[k] = v
  end
  rodeo._set_exec(nil)
  if not ok then
    error(err, 2)
  end
end

T.test('local split navigation stays inside Neovim without calling rodeo', function()
  with_rodeo_env(function()
    local calls = 0
    rodeo._set_exec(function()
      calls = calls + 1
      return '{}', '', 0
    end)
    vim.cmd('only!')
    vim.cmd('vsplit')
    local right_win = vim.api.nvim_get_current_win()
    nav.move_cursor('left')
    T.ok(vim.api.nvim_get_current_win() ~= right_win)
    T.eq(calls, 0)
    vim.cmd('only!')
  end)
end)

T.test('at edge with neighbor delegates focus --direction', function()
  with_rodeo_env(function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      if args[2] == 'edges' then
        return vim.json.encode({
          result = {
            edges = {
              pane_id = 'p2',
              left = false,
              right = true,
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
    nav.move_cursor('left')
    T.eq(#calls, 2)
    T.eq(calls[1], { 'pane', 'edges', '--current' })
    T.eq(calls[2], { 'pane', 'focus', '--direction', 'left', '--current' })
  end)
end)

T.test('3-pane edge wrap uses direct focus --pane to jump to farthest opposite pane', function()
  with_rodeo_env(function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      if args[2] == 'edges' then
        return vim.json.encode({
          result = {
            edges = {
              pane_id = 'p3',
              left = false,
              right = true,
              up = true,
              down = true,
              layout = {
                zoomed = false,
                panes = {
                  { pane_id = 'p1', rect = { x = 0, y = 0, width = 40, height = 40 } },
                  { pane_id = 'p2', rect = { x = 40, y = 0, width = 40, height = 40 } },
                  { pane_id = 'p3', rect = { x = 80, y = 0, width = 40, height = 40 } },
                },
              },
            },
          },
        }), '', 0
      end
      return '{}', '', 0
    end)
    vim.cmd('only!')
    nav.move_cursor('right')
    T.eq(calls[#calls], { 'pane', 'focus', '--pane', 'p1' })
  end)
end)

T.test('zoomed pane auto-unzooms then re-reads edges before focusing', function()
  with_rodeo_env(function()
    local edge_reads = 0
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      if args[2] == 'edges' then
        edge_reads = edge_reads + 1
        return vim.json.encode({
          result = {
            edges = {
              pane_id = 'p2',
              left = edge_reads == 1,
              right = true,
              up = true,
              down = true,
              layout = { zoomed = edge_reads == 1, panes = {} },
            },
          },
        }), '', 0
      end
      return '{}', '', 0
    end)
    vim.cmd('only!')
    nav.move_cursor('left')
    T.eq(calls[1], { 'pane', 'edges', '--current' })
    T.eq(calls[2], { 'pane', 'zoom', '--off', '--current' })
    T.eq(calls[3], { 'pane', 'edges', '--current' })
    T.eq(calls[4], { 'pane', 'focus', '--direction', 'left', '--current' })
  end)
end)

T.test('nav_at_edge=stop wraps within Neovim instead of crossing to opposite rodeo pane', function()
  with_rodeo_env(function()
    config.nav_at_edge = 'stop'
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      return vim.json.encode({
        result = {
          edges = {
            pane_id = 'p2',
            left = false,
            right = true,
            up = true,
            down = true,
            layout = {
              zoomed = false,
              panes = {
                { pane_id = 'p1', rect = { x = 0, y = 0, width = 60, height = 40 } },
                { pane_id = 'p2', rect = { x = 60, y = 0, width = 60, height = 40 } },
              },
            },
          },
        },
      }), '', 0
    end)
    vim.cmd('only!')
    vim.cmd('vsplit')
    local right_win = vim.api.nvim_get_current_win()
    nav.move_cursor('right')
    T.ok(vim.api.nvim_get_current_win() ~= right_win, 'should wrap locally inside Neovim')
    T.eq(#calls, 1, 'should not call rodeo focus when nav_at_edge=stop')
    vim.cmd('only!')
  end)
end)

T.test('at_edge=split splits normal window and skips sidebar', function()
  with_rodeo_env(function()
    config.at_edge = 'split'
    rodeo._set_exec(function()
      return vim.json.encode({
        result = {
          edges = {
            pane_id = 'p1',
            left = true,
            right = true,
            up = true,
            down = true,
            layout = { zoomed = false, panes = {} },
          },
        },
      }), '', 0
    end)
    vim.cmd('only!')
    local b = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(b)
    vim.bo[b].buftype = ''
    vim.bo[b].filetype = 'lua'
    nav.move_cursor('right')
    T.eq(#vim.api.nvim_tabpage_list_wins(0), 2)

    vim.cmd('only!')
    vim.bo[b].filetype = 'neo-tree'
    nav.move_cursor('right')
    T.eq(#vim.api.nvim_tabpage_list_wins(0), 1)
    vim.bo[b].filetype = ''
  end)
end)

T.test('embedded float navigates directly to neighbor split without focusing parent first', function()
  with_rodeo_env(function()
    vim.cmd('only!')
    local left_win = vim.api.nvim_get_current_win()
    vim.cmd('vsplit')
    local right_win = vim.api.nvim_get_current_win()
    local fbuf = vim.api.nvim_create_buf(false, true)
    local float_win = vim.api.nvim_open_win(fbuf, true, {
      relative = 'win',
      win = left_win,
      row = 0,
      col = 0,
      width = 10,
      height = 5,
      zindex = 40,
    })
    T.eq(vim.api.nvim_get_current_win(), float_win)
    nav.move_cursor('right')
    T.eq(vim.api.nvim_get_current_win(), right_win)
    pcall(vim.api.nvim_win_close, float_win, true)
    vim.cmd('only!')
  end)
end)

local function with_remote_osc_env(fn)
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
  config.unzoom_on_nav = true
  config.nav_at_edge = 'wrap'
  config.at_edge = 'wrap'
  local ok, err = xpcall(fn, debug.traceback)
  for k, v in pairs(saved) do
    vim.env[k] = v
  end
  config.transport = 'auto'
  rodeo._set_exec(nil)
  rodeo._set_osc(nil)
  if not ok then
    error(err, 2)
  end
end

T.test('true float forwards directly to rodeo focus', function()
  with_rodeo_env(function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      return '{}', '', 0
    end)
    vim.cmd('only!')
    local fbuf = vim.api.nvim_create_buf(false, true)
    local float_win = vim.api.nvim_open_win(fbuf, true, {
      relative = 'editor',
      row = 1,
      col = 1,
      width = 10,
      height = 5,
      zindex = 50,
    })
    nav.move_cursor('left')
    T.eq(calls, { { 'pane', 'focus', '--direction', 'left', '--current' } })
    vim.api.nvim_win_close(float_win, true)
  end)
end)

T.test('remote osc: single window at edge emits focus OSC with zero CLI calls', function()
  with_remote_osc_env(function()
    local sent, exec_calls = {}, 0
    rodeo._set_exec(function()
      exec_calls = exec_calls + 1
      return '{}', '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    vim.cmd('only!')
    nav.move_cursor('right')
    T.eq(exec_calls, 0)
    T.eq(sent, { '\27]7578;rodeo;focus;right\7' })
  end)
end)

T.test('remote osc: multi-split at edge in 2-pane tab emits focus OSC', function()
  with_remote_osc_env(function()
    local sent, exec_calls = {}, 0
    rodeo._set_exec(function()
      exec_calls = exec_calls + 1
      return vim.json.encode({
        result = {
          edges = {
            pane_id = 'p1',
            left = true,
            right = false,
            up = true,
            down = true,
            layout = {
              zoomed = false,
              panes = {
                { pane_id = 'p1', rect = { x = 0, y = 0, width = 60, height = 40 } },
                { pane_id = 'p2', rect = { x = 60, y = 0, width = 60, height = 40 } },
              },
            },
          },
        },
      }), '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    vim.cmd('only!')
    vim.cmd('vsplit')
    nav.move_cursor('right')
    T.eq(exec_calls, 1)
    T.eq(sent, { '\27]7578;rodeo;focus;right\7' })
    vim.cmd('only!')
  end)
end)

T.test('remote osc: multi-split at edge in 1-pane tab wraps locally without emitting OSC', function()
  with_remote_osc_env(function()
    local sent = {}
    rodeo._set_exec(function()
      return vim.json.encode({
        result = {
          edges = {
            pane_id = 'p1',
            left = true,
            right = true,
            up = true,
            down = true,
            layout = {
              zoomed = false,
              panes = {
                { pane_id = 'p1', rect = { x = 0, y = 0, width = 120, height = 40 } },
              },
            },
          },
        },
      }), '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    vim.cmd('only!')
    vim.cmd('vsplit')
    local right_win = vim.api.nvim_get_current_win()
    nav.move_cursor('right')
    T.ok(vim.api.nvim_get_current_win() ~= right_win)
    T.eq(#sent, 0)
    vim.cmd('only!')
  end)
end)

T.test('remote osc: true float emits focus OSC with zero CLI calls', function()
  with_remote_osc_env(function()
    local sent, exec_calls = {}, 0
    rodeo._set_exec(function()
      exec_calls = exec_calls + 1
      return '{}', '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    vim.cmd('only!')
    local fbuf = vim.api.nvim_create_buf(false, true)
    local float_win = vim.api.nvim_open_win(fbuf, true, {
      relative = 'editor',
      row = 1,
      col = 1,
      width = 10,
      height = 5,
      zindex = 50,
    })
    nav.move_cursor('left')
    T.eq(exec_calls, 0)
    T.eq(sent, { '\27]7578;rodeo;focus;left\7' })
    vim.api.nvim_win_close(float_win, true)
  end)
end)

T.test('remote osc: command-line window emits focus OSC with zero CLI calls', function()
  with_remote_osc_env(function()
    local win_mod = require('rodeo-splits.win')
    local orig_cmdwin = win_mod.is_command_line_window
    win_mod.is_command_line_window = function()
      return true
    end
    local sent, exec_calls = {}, 0
    rodeo._set_exec(function()
      exec_calls = exec_calls + 1
      return '{}', '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    vim.cmd('only!')
    local ok, err = xpcall(function()
      nav.move_cursor('right')
    end, debug.traceback)
    win_mod.is_command_line_window = orig_cmdwin
    if not ok then
      error(err, 2)
    end
    T.eq(exec_calls, 0)
    T.eq(sent, { '\27]7578;rodeo;focus;right\7' })
  end)
end)

T.summary()
