--- Global keymaps, configured through `opts.keys`.
local config = require("pi-hole.config")
local context = require("pi-hole.context")
local models = require("pi-hole.models")
local panel = require("pi-hole.ui.panel")
local popup = require("pi-hole.ui.popup")
local sessions = require("pi-hole.sessions")
local state = require("pi-hole.state")

local M = {}

--- Create the keymaps named in `config.values.keys`.
function M.setup()
  if config.values.keys.toggle_transcript then
    vim.keymap.set("n", config.values.keys.toggle_transcript, function()
      panel.toggle()
    end, { silent = true, desc = "Toggle Pi transcript" })
  end

  if config.values.keys.open_prompt then
    vim.keymap.set({ "n", "v", "x" }, config.values.keys.open_prompt, function()
      state.selection = context.get_selection()
      state.context = context.capture()
      popup.open()
    end, { silent = true, desc = "Open Pi prompt popup" })
  end

  if config.values.keys.new_session then
    vim.keymap.set("n", config.values.keys.new_session, function()
      sessions.new()
    end, { silent = true, desc = "Start new Pi session" })
  end

  if config.values.keys.resume_session then
    vim.keymap.set("n", config.values.keys.resume_session, function()
      sessions.resume()
    end, { silent = true, desc = "Resume previous Pi session" })
  end

  if config.values.keys.rename_session then
    vim.keymap.set("n", config.values.keys.rename_session, function()
      sessions.rename()
    end, { silent = true, desc = "Rename current Pi session" })
  end

  if config.values.keys.select_model then
    vim.keymap.set("n", config.values.keys.select_model, function()
      models.select_model()
    end, { silent = true, desc = "Select Pi model" })
  end

  if config.values.keys.select_thinking then
    vim.keymap.set("n", config.values.keys.select_thinking, function()
      models.select_thinking()
    end, { silent = true, desc = "Select Pi thinking/reasoning level" })
  end
end

return M
