local config = require('rodeo-splits.config')
local rodeo = require('rodeo-splits.rodeo')

local function with_env(overrides, fn)
  local saved = {}
  for k, v in pairs(overrides) do
    saved[k] = vim.env[k]
    if v == false then
      vim.env[k] = nil
    else
      vim.env[k] = v
    end
  end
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

T.test('is_in_session detects live/headless rodeo panes and excludes plain herdr', function()
  with_env({
    RODEO_CTL_SOCKET = '/tmp/rodeo.sock',
    HC_TERMINAL_ID = false,
    HERDR_BIN_PATH = false,
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    T.ok(rodeo.is_in_session())
    T.eq(rodeo.current_pane_id(), 'p1')
  end)

  -- Headless/migrated rodeo pane has HC_TERMINAL_ID without RODEO_CTL_SOCKET
  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = 't2c',
    HERDR_BIN_PATH = false,
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    T.ok(rodeo.is_in_session())
  end)

  -- Explicit HERDR_BIN_PATH pointing to rodeo also identifies rodeo
  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = false,
    HERDR_BIN_PATH = '/Users/dev/.local/bin/rodeo',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    T.ok(rodeo.is_in_session())
  end)

  -- Plain herdr session must NOT activate rodeo-splits
  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = false,
    HERDR_BIN_PATH = '/opt/homebrew/bin/herdr',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'w1:p1',
  }, function()
    T.eq(rodeo.is_in_session(), false)
    T.eq(rodeo.current_pane_id(), nil)
  end)
end)

T.test('rodeo_bin precedence: config > RODEO_BIN_PATH > HERDR_BIN_PATH > rodeo', function()
  with_env({ RODEO_BIN_PATH = '/r/bin', HERDR_BIN_PATH = '/h/bin' }, function()
    config.rodeo_bin = '/cfg/bin'
    T.eq(rodeo.rodeo_bin(), '/cfg/bin')
    config.rodeo_bin = nil
    T.eq(rodeo.rodeo_bin(), '/r/bin')
    vim.env.RODEO_BIN_PATH = nil
    T.eq(rodeo.rodeo_bin(), '/h/bin')
    vim.env.HERDR_BIN_PATH = nil
    T.eq(rodeo.rodeo_bin(), 'rodeo')
  end)
end)

T.test('get_pane_state parses single pane edges call including zoomed and panes', function()
  with_env({
    RODEO_CTL_SOCKET = '/tmp/rodeo.sock',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p3',
  }, function()
    local calls = {}
    rodeo._set_exec(function(args)
      calls[#calls + 1] = args
      return vim.json.encode({
        ok = true,
        result = {
          type = 'pane_edges',
          edges = {
            pane_id = 'p3',
            left = false,
            right = true,
            up = true,
            down = true,
            layout = {
              zoomed = true,
              panes = {
                { pane_id = 'p1', rect = { x = 0, y = 0, width = 40, height = 40 } },
                { pane_id = 'p2', rect = { x = 40, y = 0, width = 40, height = 40 } },
                { pane_id = 'p3', rect = { x = 80, y = 0, width = 40, height = 40 } },
              },
            },
          },
        },
      }), '', 0
    end)

    local st = rodeo.get_pane_state()
    T.eq(#calls, 1)
    T.eq(calls[1], { 'pane', 'edges', '--current' })
    T.eq(st.pane_id, 'p3')
    T.eq(st.edges, { left = false, right = true, up = true, down = true })
    T.eq(st.zoomed, true)
    T.eq(#st.panes, 3)

    -- Wrap-around right from p3 -> farthest left p1 (skips p2)
    T.eq(rodeo.find_wrap_pane(st, 'right'), 'p1')
    -- Wrap-around left from p1 -> farthest right p3
    st.pane_id = 'p1'
    T.eq(rodeo.find_wrap_pane(st, 'left'), 'p3')
  end)
end)

T.test('get_pane_state returns nil on error, timeout, or malformed JSON', function()
  with_env({
    RODEO_CTL_SOCKET = '/tmp/rodeo.sock',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    rodeo._set_exec(function()
      return nil, 'timeout', 124
    end)
    T.eq(rodeo.get_pane_state(), nil)

    rodeo._set_exec(function()
      return '{bad json', '', 0
    end)
    T.eq(rodeo.get_pane_state(), nil)
  end)
end)

T.test('find_wrap_pane prefers overlapping perpendicular span on 2D layout', function()
  local state = {
    pane_id = 'p_top_right',
    panes = {
      { pane_id = 'p_top_left', rect = { x = 0, y = 0, width = 50, height = 20 } },
      { pane_id = 'p_bot_left', rect = { x = 0, y = 20, width = 50, height = 20 } },
      { pane_id = 'p_top_right', rect = { x = 50, y = 0, width = 50, height = 20 } },
    },
  }
  T.eq(rodeo.find_wrap_pane(state, 'right'), 'p_top_left')
  -- Neither pane overlaps p_top_right horizontally; wrapping 'up' picks bottom-most (p_bot_left).
  T.eq(rodeo.find_wrap_pane(state, 'up'), 'p_bot_left')
end)

T.test('focus_pane_id invokes direct --pane CLI', function()
  with_env({
    RODEO_CTL_SOCKET = '/tmp/rodeo.sock',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p3',
  }, function()
    local seen
    rodeo._set_exec(function(args)
      seen = args
      return '{}', '', 0
    end)
    T.ok(rodeo.focus_pane_id('p1'))
    T.eq(seen, { 'pane', 'focus', '--pane', 'p1' })
  end)
end)

T.test('transport auto-detects cli locally and osc remotely with explicit overrides', function()
  with_env({
    RODEO_CTL_SOCKET = '/tmp/rodeo.sock',
    HC_TERMINAL_ID = false,
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    config.transport = 'auto'
    T.eq(rodeo.transport(), 'cli')
    config.transport = 'osc'
    T.eq(rodeo.transport(), 'osc')
    config.transport = 'cli'
    T.eq(rodeo.transport(), 'cli')
  end)

  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = 't1',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    config.transport = 'auto'
    T.eq(rodeo.transport(), 'osc')
    config.transport = 'cli'
    T.eq(rodeo.transport(), 'cli')
  end)

  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = false,
    HERDR_BIN_PATH = false,
    HERDR_ENV = false,
    HERDR_PANE_ID = false,
  }, function()
    config.transport = 'auto'
    T.eq(rodeo.transport(), 'cli')
  end)
end)

T.test('osc transport emits OSC 7578 sequences for focus, resize, and unzoom', function()
  with_env({
    RODEO_CTL_SOCKET = false,
    HC_TERMINAL_ID = 't1',
    HERDR_ENV = '1',
    HERDR_PANE_ID = 'p1',
  }, function()
    local sent = {}
    local exec_calls = 0
    rodeo._set_exec(function()
      exec_calls = exec_calls + 1
      return '{}', '', 0
    end)
    rodeo._set_osc(function(seq)
      sent[#sent + 1] = seq
      return true
    end)
    T.ok(rodeo.focus_pane('right'))
    T.ok(rodeo.resize_pane('left', 0.03))
    T.ok(rodeo.unzoom())
    T.eq(exec_calls, 0)
    T.eq(sent, {
      '\27]7578;rodeo;focus;right\7',
      '\27]7578;rodeo;resize;left;0.0300\7',
      '\27]7578;rodeo;unzoom\7',
    })
  end)
end)

T.summary()
