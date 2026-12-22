---Shared config file (`rodeo-splits.conf`) & Neovim->rodeo key translator.
---Keeps no require dependency on other rodeo-splits modules (cycle-free).
---@class RodeoSplitsConf
local M = {}

local MOD = { C = 'ctrl', M = 'alt', A = 'alt', S = 'shift' }
local SPECIAL = {
  left = 'left',
  right = 'right',
  up = 'up',
  down = 'down',
  cr = 'enter',
  enter = 'enter',
  ['return'] = 'enter',
  tab = 'tab',
  esc = 'esc',
  escape = 'esc',
  space = 'space',
  bs = 'backspace',
  backspace = 'backspace',
  del = 'delete',
  delete = 'delete',
  ins = 'insert',
  insert = 'insert',
  home = 'home',
  ['end'] = 'end',
  pageup = 'pageup',
  pgup = 'pageup',
  pagedown = 'pagedown',
  pgdn = 'pagedown',
}

local MARKER = '# rodeo-splits-generated-v1'
local SCRIPTS = { 'rodeo-nav.sh', 'rodeo-resize.sh' }
local uv = vim.uv or vim.loop

---Resolve this plugin's root directory from `conf.lua`'s path.
---@return string
function M.plugin_root()
  local src = debug.getinfo(1, 'S').source
  local path = src:sub(1, 1) == '@' and src:sub(2) or src
  return vim.fn.fnamemodify(path, ':p:h:h:h')
end

---Target directory where helper scripts are installed.
---Precedence: explicit override > RODEO_SPLITS_BIN_DIR > ~/.local/bin.
---@param override string|nil
---@return string
function M.scripts_dir(override)
  if override and override ~= '' then
    return vim.fn.expand(override)
  end
  local env_dir = vim.env.RODEO_SPLITS_BIN_DIR
  if env_dir and env_dir ~= '' then
    return vim.fn.expand(env_dir)
  end
  return (vim.env.HOME or '~') .. '/.local/bin'
end

local function read_all(path)
  local f = io.open(path, 'rb')
  if not f then
    return nil
  end
  local data = f:read('*a')
  f:close()
  return data
end

local function is_user_executable(path)
  local stat = uv.fs_stat(path)
  return stat ~= nil and stat.mode ~= nil and bit.band(stat.mode, 0x40) ~= 0
end

---Idempotently install helper scripts into `dest_dir` (default ~/.local/bin) with mode 0755.
---Skips rewriting when destination bytes match source and execute bit is already set.
---@param dest_dir string|nil
---@return boolean ok, string|nil err
function M.install_scripts(dest_dir)
  local root = M.plugin_root()
  local target_dir = M.scripts_dir(dest_dir)
  vim.fn.mkdir(target_dir, 'p')

  for _, name in ipairs(SCRIPTS) do
    local src = root .. '/scripts/' .. name
    local dest = target_dir .. '/' .. name
    local src_bytes = read_all(src)
    if not src_bytes then
      local msg = 'rodeo-splits: missing bundled script: ' .. src
      vim.notify(msg, vim.log.levels.WARN)
      return false, msg
    end

    if read_all(dest) == src_bytes and is_user_executable(dest) then
      -- Already up to date and executable; keep inode/mtime untouched.
    else
      local tmp = dest .. '.tmp.' .. vim.fn.getpid() .. '.' .. tostring(uv.hrtime())
      local f, oerr = io.open(tmp, 'wb')
      if not f then
        pcall(os.remove, tmp)
        vim.notify('rodeo-splits: failed to open script temp file: ' .. tostring(oerr), vim.log.levels.WARN)
        return false, oerr
      end
      local wok, werr = f:write(src_bytes)
      local cok, cerr = f:close()
      if (not wok) or (not cok) then
        local why = (not wok) and werr or cerr
        pcall(os.remove, tmp)
        vim.notify('rodeo-splits: failed to write script temp file: ' .. tostring(why), vim.log.levels.WARN)
        return false, why
      end
      local chmod_ok, chmod_err = uv.fs_chmod(tmp, tonumber('755', 8))
      if not chmod_ok then
        pcall(os.remove, tmp)
        vim.notify('rodeo-splits: failed to chmod script: ' .. tostring(chmod_err), vim.log.levels.WARN)
        return false, chmod_err
      end
      local rok, rerr = os.rename(tmp, dest)
      if not rok then
        pcall(os.remove, tmp)
        vim.notify('rodeo-splits: failed to install script: ' .. tostring(rerr), vim.log.levels.WARN)
        return false, rerr
      end
    end
  end

  return true
end

M.SCRIPTS = SCRIPTS

---Path to the shared config file used by both Lua and POSIX scripts.
---Precedence: (1) RODEO_SPLITS_CONFIG, (2) XDG_CONFIG_HOME/rodeo/rodeo-splits.conf,
---(3) ~/.config/rodeo/rodeo-splits.conf.
---@return string
function M.path()
  local explicit = vim.env.RODEO_SPLITS_CONFIG
  if explicit and explicit ~= '' then
    return explicit
  end
  local xdg = vim.env.XDG_CONFIG_HOME
  local base = (xdg and xdg:sub(1, 1) == '/') and xdg or ((vim.env.HOME or '~') .. '/.config')
  return base .. '/rodeo/rodeo-splits.conf'
end

---Translate a Neovim key notation (e.g. `<C-h>`, `<M-S-Left>`, `h`) into
---rodeo chord notation (e.g. `ctrl+h`, `alt+shift+left`, `h`).
---Rejects `<D-...>` (cmd/super) because rodeo's key parser does not support it.
---@param nvim_key string
---@return string|nil
function M.to_rodeo(nvim_key)
  if type(nvim_key) ~= 'string' or nvim_key == '' then
    return nil
  end
  if not nvim_key:match('^<.+>$') then
    return nvim_key:lower()
  end
  local inner = nvim_key:sub(2, -2)
  local mods, key = {}, nil
  for part in inner:gmatch('[^-]+') do
    local up = part:upper()
    if up == 'D' or up == 'CMD' or up == 'SUPER' then
      vim.notify(
        ('rodeo-splits: unsupported modifier in key %q (rodeo only supports ctrl/alt/shift)'):format(nvim_key),
        vim.log.levels.WARN
      )
      return nil
    end
    local mod = MOD[up]
    if mod then
      mods[#mods + 1] = mod
    else
      key = SPECIAL[part:lower()] or part:lower()
    end
  end
  if not key then
    return nil
  end
  mods[#mods + 1] = key
  return table.concat(mods, '+')
end

---Atomically write managed keys to `rodeo-splits.conf`.
---Skips disk write if existing content is byte-identical.
---@param resolved table
---@return boolean ok, string|nil err
function M.write(resolved)
  local path = M.path()
  local lines = {
    MARKER,
    '# Generated by rodeo-splits.nvim setup(). Do not edit by hand.',
    'nav_key_left=' .. resolved.nav_keys.left,
    'nav_key_down=' .. resolved.nav_keys.down,
    'nav_key_up=' .. resolved.nav_keys.up,
    'nav_key_right=' .. resolved.nav_keys.right,
    'resize_key_left=' .. resolved.resize_keys.left,
    'resize_key_down=' .. resolved.resize_keys.down,
    'resize_key_up=' .. resolved.resize_keys.up,
    'resize_key_right=' .. resolved.resize_keys.right,
    'unzoom_on_nav=' .. (resolved.unzoom_on_nav == false and 'false' or 'true'),
    'nav_at_edge=' .. (resolved.nav_at_edge == 'stop' and 'stop' or 'wrap'),
  }
  local content = table.concat(lines, '\n') .. '\n'

  local existing = io.open(path, 'r')
  if existing then
    local prev = existing:read('*a')
    existing:close()
    if prev == content then
      return true
    end
  end

  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  local tmp = path .. '.tmp.' .. vim.fn.getpid() .. '.' .. tostring(uv.hrtime())
  local f, err = io.open(tmp, 'w')
  if not f then
    pcall(os.remove, tmp)
    vim.notify('rodeo-splits: failed to open conf temp file: ' .. tostring(err), vim.log.levels.WARN)
    return false, err
  end
  local wok, werr = f:write(content)
  local cok, cerr = f:close()
  if (not wok) or (not cok) then
    local why = (not wok) and werr or cerr
    pcall(os.remove, tmp)
    vim.notify('rodeo-splits: failed to write conf temp file: ' .. tostring(why), vim.log.levels.WARN)
    return false, why
  end
  local ok, rerr = os.rename(tmp, path)
  if not ok then
    pcall(os.remove, tmp)
    vim.notify('rodeo-splits: failed to write conf: ' .. tostring(rerr), vim.log.levels.WARN)
  end
  return ok, rerr
end

return M
