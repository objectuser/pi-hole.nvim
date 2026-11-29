--- User commands.
local log = require("pi-hole.log")
local models = require("pi-hole.models")
local panel = require("pi-hole.ui.panel")
local popup = require("pi-hole.ui.popup")
local sessions = require("pi-hole.sessions")

local M = {}

--- Create the `:Pi*` user commands.
function M.setup()
  local function define(name, fn)
    vim.api.nvim_create_user_command(name, function()
      fn()
    end, {})
  end

  define("PiToggleTranscript", panel.toggle)
  define("PiPrompt", popup.open)
  define("PiSessionNew", sessions.new)
  define("PiSessionRename", sessions.rename)
  define("PiSessionResume", sessions.resume)
  define("PiModel", models.select_model)
  define("PiThinking", models.select_thinking)
  define("PiLog", log.view)
end

return M
