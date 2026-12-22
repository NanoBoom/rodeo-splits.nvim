local config = require('rodeo-splits.config')

local orig_cfg = vim.env.RODEO_SPLITS_CONFIG
local orig_bin = vim.env.RODEO_SPLITS_BIN_DIR
local tmpdir = vim.fn.tempname()
vim.fn.mkdir(tmpdir, 'p')
vim.env.RODEO_SPLITS_CONFIG = tmpdir .. '/rodeo-splits.conf'
vim.env.RODEO_SPLITS_BIN_DIR = tmpdir .. '/bin'

T.test('defaults match confirmed design', function()
  config.setup()
  T.eq(config.default_amount, 0.03)
  T.eq(config.neovim_amount, 3)
  T.eq(config.at_edge, 'wrap')
  T.eq(config.nav_at_edge, 'wrap')
  T.eq(config.unzoom_on_nav, true)
  T.eq(config.cli_timeout_ms, 1000)
  T.eq(config.nav_keys, { left = 'ctrl+h', down = 'ctrl+j', up = 'ctrl+k', right = 'ctrl+l' })
  T.eq(config.resize_keys, {
    left = 'alt+shift+left',
    down = 'alt+shift+down',
    up = 'alt+shift+up',
    right = 'alt+shift+right',
  })
end)

T.test('setup translates custom chords and ignores invalid D- modifier', function()
  local orig_notify = vim.notify
  vim.notify = function() end
  config.setup({
    nav_keys = { left = '<M-Left>', right = '<D-r>' },
    resize_keys = { left = '<M-h>' },
    unzoom_on_nav = false,
    nav_at_edge = 'stop',
    ignored_filetypes = { 'custom-ft' },
  })
  vim.notify = orig_notify
  T.eq(config.nav_keys.left, 'alt+left')
  T.eq(config.nav_keys.right, 'ctrl+l')
  T.eq(config.resize_keys.left, 'alt+h')
  T.eq(config.resize_keys.down, 'alt+shift+down')
  T.eq(config.unzoom_on_nav, false)
  T.eq(config.nav_at_edge, 'stop')
  -- Array fields replace defaults cleanly instead of concatenating
  T.eq(config.ignored_filetypes, { 'custom-ft' })

  local f = assert(io.open(vim.env.RODEO_SPLITS_CONFIG, 'r'))
  local text = f:read('*a')
  f:close()
  T.ok(text:find('nav_key_left=alt+left\n', 1, true) ~= nil)
  T.ok(text:find('resize_key_left=alt+h\n', 1, true) ~= nil)
end)

T.test('subsequent setup resets omitted options to defaults', function()
  config.setup({})
  T.eq(config.unzoom_on_nav, true)
  T.eq(config.nav_at_edge, 'wrap')
  T.eq(config.nav_keys.left, 'ctrl+h')
  T.ok(vim.tbl_contains(config.ignored_filetypes, 'neo-tree'))
end)

vim.env.RODEO_SPLITS_CONFIG = orig_cfg
vim.env.RODEO_SPLITS_BIN_DIR = orig_bin
vim.fn.delete(tmpdir, 'rf')
T.summary()
