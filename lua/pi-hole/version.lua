--- Which versions are running: the plugin (from its git checkout) and Pi
--- (from `pi --version`).
local config = require("pi-hole.config")
local log = require("pi-hole.log")

local M = {}

--- The directory of the plugin: the parent of `lua/`.
---@return string
function M.root()
  local source = debug.getinfo(1, "S").source:sub(2)
  return vim.fn.fnamemodify(source, ":p:h:h:h")
end

local cached

--- Describe the plugin's checkout, e.g. `2a86642` or `2a86642-dirty`.
---
--- Uses `git describe --always --dirty`, so a tag is included when there is
--- one. Returns nil when the plugin is not its own git checkout (for example
--- an installed archive); a parent repository is deliberately not consulted.
---@param root string|nil the plugin directory; for tests, bypasses the cache
---@return string|nil
function M.get(root)
  if root == nil and cached ~= nil then
    return cached or nil
  end

  local dir = root or M.root()
  local result
  if vim.uv.fs_stat(dir .. "/.git") then
    local ok, out = pcall(function()
      return vim
        .system({ "git", "-C", dir, "describe", "--always", "--dirty", "--abbrev=7" }, { text = true })
        :wait(2000)
    end)
    if ok and out.code == 0 then
      result = vim.trim(out.stdout)
    end
  end

  if root == nil then
    cached = result or false
  end
  return result
end

-- Pi's version: nil until asked for, false when it could not be determined.
---@type string|false|nil
local pi_version
local pi_waiters = {}
local pi_loading = false

--- Pi's version if already known: a string, `false` when it could not be
--- determined, or nil while it is unknown or still being fetched.
---@return string|false|nil
function M.pi()
  return pi_version
end

--- The command that prints Pi's version.
---@return string[]
local function version_cmd()
  local cmd = config.values.rpc.version_cmd
  if cmd then
    return cmd
  end
  return { config.values.rpc.cmd[1], "--version" }
end

--- Find out Pi's version without blocking, then call `on_done` (scheduled).
--- The answer is cached, so Pi is only asked once per session.
---@param on_done fun(version: string|false)|nil
function M.load_pi(on_done)
  if pi_version ~= nil then
    if on_done then
      vim.schedule(function()
        on_done(pi_version)
      end)
    end
    return
  end

  if on_done then
    table.insert(pi_waiters, on_done)
  end
  if pi_loading then
    return
  end
  pi_loading = true

  local function finish(version)
    pi_version = version or false
    pi_loading = false
    log.write("info", "Pi version", pi_version or "unknown")
    local waiters = pi_waiters
    pi_waiters = {}
    for _, waiter in ipairs(waiters) do
      pcall(waiter, pi_version)
    end
  end

  local ok = pcall(vim.system, version_cmd(), { text = true, timeout = 10000 }, function(out)
    vim.schedule(function()
      local first_line = vim.trim((out.stdout or ""):match("[^\r\n]+") or "")
      finish(out.code == 0 and first_line ~= "" and first_line or nil)
    end)
  end)
  if not ok then
    -- the executable could not be started
    vim.schedule(function()
      finish(nil)
    end)
  end
end

return M
