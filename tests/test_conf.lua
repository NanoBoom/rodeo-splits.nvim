local conf = require('rodeo-splits.conf')

local function with_tmp_conf(fn)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local orig_cfg = vim.env.RODEO_SPLITS_CONFIG
  local orig_xdg = vim.env.XDG_CONFIG_HOME
  vim.env.RODEO_SPLITS_CONFIG = dir .. '/rodeo-splits.conf'
  local ok, err = xpcall(function()
    fn(dir, vim.env.RODEO_SPLITS_CONFIG)
  end, debug.traceback)
  vim.env.RODEO_SPLITS_CONFIG = orig_cfg
  vim.env.XDG_CONFIG_HOME = orig_xdg
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err, 2)
  end
end

T.test('to_rodeo translates standard modifiers and special keys', function()
  local cases = {
    { '<C-h>', 'ctrl+h' },
    { '<C-j>', 'ctrl+j' },
    { '<C-k>', 'ctrl+k' },
    { '<C-l>', 'ctrl+l' },
    { '<M-S-Left>', 'alt+shift+left' },
    { '<M-S-Right>', 'alt+shift+right' },
    { '<M-S-Up>', 'alt+shift+up' },
    { '<M-S-Down>', 'alt+shift+down' },
    { '<A-j>', 'alt+j' },
    { '<CR>', 'enter' },
    { '<Esc>', 'esc' },
    { '<BS>', 'backspace' },
    { '<Del>', 'delete' },
    { '<Space>', 'space' },
    { '<Tab>', 'tab' },
    { 'h', 'h' },
    { '', nil },
    { '<C->', nil },
  }
  for _, c in ipairs(cases) do
    T.eq(conf.to_rodeo(c[1]), c[2], 'key ' .. c[1])
  end
end)

T.test('to_rodeo rejects cmd/super modifier with warning', function()
  local warned = false
  local orig = vim.notify
  vim.notify = function(msg, level)
    if level == vim.log.levels.WARN and msg:find('unsupported modifier', 1, true) then
      warned = true
    end
  end
  local ok, res = pcall(conf.to_rodeo, '<D-h>')
  vim.notify = orig
  T.ok(ok)
  T.eq(res, nil)
  T.ok(warned, 'expected WARN notification for <D-h>')
end)

T.test('path honors RODEO_SPLITS_CONFIG and XDG_CONFIG_HOME', function()
  local orig_cfg = vim.env.RODEO_SPLITS_CONFIG
  local orig_xdg = vim.env.XDG_CONFIG_HOME
  vim.env.RODEO_SPLITS_CONFIG = '/tmp/custom-rodeo-splits.conf'
  vim.env.XDG_CONFIG_HOME = '/tmp/xdg'
  T.eq(conf.path(), '/tmp/custom-rodeo-splits.conf')
  vim.env.RODEO_SPLITS_CONFIG = nil
  T.eq(conf.path(), '/tmp/xdg/rodeo/rodeo-splits.conf')
  vim.env.RODEO_SPLITS_CONFIG = orig_cfg
  vim.env.XDG_CONFIG_HOME = orig_xdg
end)

T.test('write creates file atomically and skips unchanged rewrite', function()
  with_tmp_conf(function(_, path)
    local resolved = {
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
    local ok, err = conf.write(resolved)
    T.ok(ok, err)
    local f = assert(io.open(path, 'r'))
    local text = f:read('*a')
    f:close()
    T.ok(text:find('# rodeo-splits-generated-v1', 1, true) ~= nil)
    T.ok(text:find('resize_key_left=alt+shift+left\n', 1, true) ~= nil)
    T.ok(text:find('unzoom_on_nav=true\n', 1, true) ~= nil)
    T.ok(text:find('nav_at_edge=wrap\n', 1, true) ~= nil)

    local stat1 = vim.uv.fs_stat(path)
    -- Rewrite identical content -> should keep same inode (skipped write)
    local ok2 = conf.write(resolved)
    T.ok(ok2)
    local stat2 = vim.uv.fs_stat(path)
    T.eq(stat2.ino, stat1.ino, 'unchanged write should be skipped')

    -- Change value -> atomic rename creates updated content
    resolved.nav_at_edge = 'stop'
    resolved.unzoom_on_nav = false
    local ok3 = conf.write(resolved)
    T.ok(ok3)
    local f2 = assert(io.open(path, 'r'))
    local text2 = f2:read('*a')
    f2:close()
    T.ok(text2:find('nav_at_edge=stop\n', 1, true) ~= nil)
    T.ok(text2:find('unzoom_on_nav=false\n', 1, true) ~= nil)
  end)
end)

T.test('install_scripts copies scripts with 0755, is idempotent, and heals drift', function()
  local dir = vim.fn.tempname()
  local dest = dir .. '/nested/bin'
  local orig_bin = vim.env.RODEO_SPLITS_BIN_DIR
  vim.env.RODEO_SPLITS_BIN_DIR = dest
  local ok, err = pcall(function()
    T.eq(conf.scripts_dir(), dest)
    local iok, ierr = conf.install_scripts()
    T.ok(iok, ierr)
    local nav_dest = dest .. '/rodeo-nav.sh'
    local rsz_dest = dest .. '/rodeo-resize.sh'
    T.eq(vim.fn.executable(nav_dest), 1)
    T.eq(vim.fn.executable(rsz_dest), 1)

    local s1 = vim.uv.fs_stat(nav_dest)
    T.ok(bit.band(s1.mode, 0x40) ~= 0, 'nav script must be user-executable')

    -- Re-run without changes -> inode preserved (skipped write)
    local iok2 = conf.install_scripts()
    T.ok(iok2)
    T.eq(vim.uv.fs_stat(nav_dest).ino, s1.ino)

    -- Drift content -> atomically repaired
    local f = assert(io.open(nav_dest, 'wb'))
    f:write('#!/bin/sh\n# stale\n')
    f:close()
    T.ok(conf.install_scripts())
    local df = assert(io.open(nav_dest, 'rb'))
    local dbytes = df:read('*a')
    df:close()
    local sf = assert(io.open(conf.plugin_root() .. '/scripts/rodeo-nav.sh', 'rb'))
    local sbytes = sf:read('*a')
    sf:close()
    T.eq(dbytes, sbytes)

    -- Missing execute bit -> restored
    assert(vim.uv.fs_chmod(rsz_dest, tonumber('644', 8)))
    T.eq(bit.band(vim.uv.fs_stat(rsz_dest).mode, 0x40), 0)
    T.ok(conf.install_scripts())
    T.ok(bit.band(vim.uv.fs_stat(rsz_dest).mode, 0x40) ~= 0)
  end)
  vim.env.RODEO_SPLITS_BIN_DIR = orig_bin
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err, 2)
  end
end)

T.summary()
