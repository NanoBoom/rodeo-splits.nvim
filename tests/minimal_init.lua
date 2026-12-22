-- Headless Neovim test harness for rodeo-splits.nvim
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.rtp:prepend(root)
vim.o.swapfile = false

local passed = 0
local failed = 0
local failures = {}

_G.T = {}

function T.test(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    failures[#failures + 1] = name .. '\n' .. tostring(err)
  end
end

function T.ok(cond, msg)
  if not cond then
    error(msg or 'expected truthy value', 2)
  end
end

function T.eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    local detail = ('expected %s, got %s'):format(vim.inspect(expected), vim.inspect(actual))
    error(msg and (msg .. ': ' .. detail) or detail, 2)
  end
end

function T.summary()
  print(('  passed=%d failed=%d'):format(passed, failed))
  if failed > 0 then
    for _, f in ipairs(failures) do
      io.stderr:write('FAIL: ' .. f .. '\n')
    end
    vim.cmd('cq!')
  end
end
