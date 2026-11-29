--- pi-hole.nvim: pair with the Pi coding agent over its headless RPC mode.
---
--- This module is the public entry point; the implementation lives in the
--- submodules under `lua/pi-hole/`.
local commands = require("pi-hole.commands")
local config = require("pi-hole.config")
local events = require("pi-hole.events")
local keymaps = require("pi-hole.keymaps")
local log = require("pi-hole.log")
local models = require("pi-hole.models")
local panel = require("pi-hole.ui.panel")
local popup = require("pi-hole.ui.popup")
local prompt = require("pi-hole.prompt")
local rpc = require("pi-hole.rpc")
local sessions = require("pi-hole.sessions")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

M.config = config.values
M.state = state

rpc.set_handlers({
  on_event = events.handle,
  on_exit = events.handle_exit,
  on_notice = transcript.append,
})

-- Public API
M.handle_rpc_event = events.handle
M.send_prompt = prompt.send
M.render_messages_to_transcript = transcript.render
M.close_transcript = panel.close
M.toggle_transcript = panel.toggle
M.open_transcript = panel.open
M.open_prompt = popup.open
M.reload_transcript = sessions.reload
M.new_session = sessions.new
M.rename_session = sessions.rename
M.list_sessions = sessions.list
M.resume_session = sessions.resume
M.select_model = models.select_model
M.select_thinking = models.select_thinking
M.view_log = log.view

--- Configure the plugin and create its commands and keymaps.
---@param opts table|nil see the README for the available options
function M.setup(opts)
  M.config = config.setup(opts)
  commands.setup()
  keymaps.setup()
end

return M
