local config = require('rodeo-splits.config')
local win = require('rodeo-splits.win')

T.test('win_position and edge checks across splits', function()
  vim.cmd('only!')
  local left_win = vim.api.nvim_get_current_win()
  T.ok(win.at_left_edge(left_win))
  T.ok(win.at_right_edge(left_win))
  T.eq(win.win_position('left', left_win), 'start')

  vim.cmd('vsplit')
  local right_win = vim.api.nvim_get_current_win()
  vim.cmd('vsplit')
  local mid_win = vim.api.nvim_get_current_win()
  -- Reset order explicitly: left_win | mid_win | right_win
  vim.cmd('wincmd h')
  left_win = vim.api.nvim_get_current_win()
  vim.cmd('wincmd l')
  mid_win = vim.api.nvim_get_current_win()
  vim.cmd('wincmd l')
  right_win = vim.api.nvim_get_current_win()

  T.eq(win.win_position('left', left_win), 'start')
  T.eq(win.win_position('left', mid_win), 'middle')
  T.eq(win.win_position('right', right_win), 'last')
  vim.cmd('only!')
end)

T.test('floating and embedded floating window classification', function()
  vim.cmd('only!')
  local base_win = vim.api.nvim_get_current_win()
  local buf1 = vim.api.nvim_create_buf(false, true)
  local true_float = vim.api.nvim_open_win(buf1, false, {
    relative = 'editor',
    row = 1,
    col = 1,
    width = 10,
    height = 5,
    zindex = 50,
  })
  T.ok(win.is_floating(true_float))
  T.eq(win.is_embedded_floating_window(true_float), false)
  vim.api.nvim_win_close(true_float, true)

  local buf2 = vim.api.nvim_create_buf(false, true)
  local embedded_win = vim.api.nvim_open_win(buf2, false, {
    relative = 'win',
    win = base_win,
    row = 0,
    col = 0,
    width = 10,
    height = 5,
    zindex = 40,
  })
  T.ok(win.is_floating(embedded_win))
  T.ok(win.is_embedded_floating_window(embedded_win))
  T.eq(win.resolve_embedded_parent(embedded_win), base_win)
  vim.api.nvim_win_close(embedded_win, true)

  local buf3 = vim.api.nvim_create_buf(false, true)
  local orphan_embedded = vim.api.nvim_open_win(buf3, false, {
    relative = 'editor',
    row = 0,
    col = 0,
    width = 10,
    height = 5,
    zindex = 30,
  })
  T.ok(win.is_embedded_floating_window(orphan_embedded))
  T.eq(win.resolve_embedded_parent(orphan_embedded), nil)
  vim.api.nvim_win_close(orphan_embedded, true)
end)

T.test('ignored filetypes, buftypes, and previewwindow', function()
  vim.cmd('only!')
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_current_buf(bufnr)
  vim.bo[bufnr].buftype = 'nofile'
  T.ok(win.is_ignored_win())
  vim.bo[bufnr].buftype = ''
  vim.bo[bufnr].filetype = 'neo-tree'
  T.ok(win.is_ignored_win())
  vim.bo[bufnr].filetype = 'lua'
  T.eq(win.is_ignored_win(), false)

  config.ignore_previewwindows = true
  vim.wo[0].previewwindow = true
  T.ok(win.is_ignored_or_preview())
  vim.wo[0].previewwindow = false
  config.ignore_previewwindows = false
end)

T.summary()
