--- File logging for diagnostics (`:PiLog`).
local config = require("pi-hole.config")

local M = {}

function M.write(level, msg, data)
  if not (config.values.log and config.values.log.enabled) then
    return
  end

  local levels_order = { debug = 1, info = 2, warn = 3, error = 4 }
  local cfg_level = (config.values.log.level or "info"):lower()
  local min_lvl = levels_order[cfg_level] or 2
  local cur_lvl = levels_order[level:lower()] or 2

  if cur_lvl < min_lvl then
    return
  end

  local ts = os.date("%Y-%m-%d %H:%M:%S")
  local entry = string.format("[%s] [%s] %s", ts, level:upper(), msg)
  if data ~= nil then
    if type(data) == "table" then
      local ok, encoded = pcall(vim.json.encode, data)
      entry = entry .. " -> " .. (ok and encoded or vim.inspect(data))
    else
      entry = entry .. " -> " .. tostring(data)
    end
  end

  local log_file = config.values.log.file or (vim.fn.stdpath("log") .. "/pi-hole.log")
  pcall(function()
    local fp = io.open(log_file, "a")
    if fp then
      fp:write(entry .. "\n")
      fp:close()
    end
  end)
end

--- Open the log file in a new tab.
function M.view()
  local log_file = config.values.log.file or (vim.fn.stdpath("log") .. "/pi-hole.log")
  if vim.fn.filereadable(log_file) == 0 then
    vim.notify("[Pi] Log file is empty or does not exist yet: " .. log_file, vim.log.levels.INFO)
    return
  end
  vim.cmd("tabnew " .. vim.fn.fnameescape(log_file))
end

return M
