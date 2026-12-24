---:checkhealth rodeo-splits
local M = {}

function M.check()
  local conf = require('rodeo-splits.conf')
  local config = require('rodeo-splits.config')
  local rodeo = require('rodeo-splits.rodeo')
  local win = require('rodeo-splits.win')

  vim.health.start('rodeo-splits')

  if rodeo.is_in_session() then
    vim.health.ok(
      ('Running inside rodeo (HERDR_PANE_ID=%s, HC_TERMINAL_ID=%s, RODEO_CTL_SOCKET=%s)'):format(
        tostring(vim.env.HERDR_PANE_ID),
        tostring(vim.env.HC_TERMINAL_ID),
        tostring(vim.env.RODEO_CTL_SOCKET)
      )
    )
  else
    vim.health.warn(
      ('Not inside a rodeo session (HERDR_ENV=%s, HERDR_PANE_ID=%s, HC_TERMINAL_ID=%s, RODEO_CTL_SOCKET=%s)'):format(
        tostring(vim.env.HERDR_ENV),
        tostring(vim.env.HERDR_PANE_ID),
        tostring(vim.env.HC_TERMINAL_ID),
        tostring(vim.env.RODEO_CTL_SOCKET)
      )
    )
  end

  local transport = rodeo.transport()
  local has_ui_send = type(vim.api.nvim_ui_send) == 'function'
  local has_tty = false
  local tty = io.open('/dev/tty', 'wb')
  if tty then
    has_tty = true
    pcall(tty.close, tty)
  end
  local can_osc = has_ui_send or has_tty
  vim.health.info(
    ('transport: %s (configured=%s, nvim_ui_send=%s, tty=%s)'):format(
      transport,
      tostring(config.transport),
      tostring(has_ui_send),
      tostring(has_tty)
    )
  )

  local bin = rodeo.rodeo_bin()
  if vim.fn.executable(bin) == 1 then
    vim.health.ok(('rodeo binary executable: %s'):format(bin))
  elseif transport == 'osc' and can_osc then
    vim.health.info(('rodeo binary not executable: %s (not required in osc transport)'):format(bin))
  else
    vim.health.error(('rodeo binary not executable: %s'):format(bin))
  end

  if rodeo.is_in_session() then
    local uv = vim.uv or vim.loop
    local t0 = uv.hrtime()
    local state = rodeo.get_pane_state()
    local ms = (uv.hrtime() - t0) / 1e6
    if state then
      vim.health.ok(
        ('pane edges round-trip: %.1f ms (pane_id=%s, zoomed=%s, edges=%s)'):format(
          ms,
          tostring(state.pane_id),
          tostring(state.zoomed),
          vim.inspect(state.edges)
        )
      )
    elseif transport == 'osc' and can_osc then
      vim.health.warn(('pane edges unavailable after %.1f ms (osc transport still works)'):format(ms))
    else
      vim.health.error(('pane edges failed or timed out after %.1f ms'):format(ms))
    end
  end

  local conf_path = conf.path()
  if vim.fn.filereadable(conf_path) == 1 then
    vim.health.ok(('shared config readable: %s'):format(conf_path))
  else
    vim.health.info(('shared config not yet written: %s (run setup() to generate)'):format(conf_path))
  end

  local bin_dir = conf.scripts_dir(config.scripts_dir)
  local root = conf.plugin_root()
  for _, name in ipairs(conf.SCRIPTS) do
    local dest = bin_dir .. '/' .. name
    local src = root .. '/scripts/' .. name
    if vim.fn.executable(dest) ~= 1 then
      vim.health.warn(('helper script missing or not executable: %s (run require("rodeo-splits").install_scripts())'):format(dest))
    else
      local sf = io.open(src, 'rb')
      local df = io.open(dest, 'rb')
      local sdata = sf and sf:read('*a')
      local ddata = df and df:read('*a')
      if sf then sf:close() end
      if df then df:close() end
      if sdata and ddata and sdata == ddata then
        vim.health.ok(('helper script installed & up to date: %s'):format(dest))
      else
        vim.health.warn(('helper script differs from plugin copy: %s (re-run install_scripts())'):format(dest))
      end
    end
  end

  vim.health.info(('cli_timeout_ms: %s'):format(tostring(config.cli_timeout_ms)))
  vim.health.info(('unzoom_on_nav: %s'):format(tostring(config.unzoom_on_nav)))
  vim.health.info(('nav_at_edge: %s'):format(tostring(config.nav_at_edge)))
  vim.health.info(
    ('current window: floating=%s embedded=%s ignored=%s cmdwin=%s'):format(
      tostring(win.is_floating()),
      tostring(win.is_embedded_floating_window()),
      tostring(win.is_ignored_win()),
      tostring(win.is_command_line_window())
    )
  )
end

return M
