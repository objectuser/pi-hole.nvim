--- Dispatch of records streamed from Pi (agent lifecycle, messages, tools)
--- into state and the transcript.
local format = require("pi-hole.format")
local log = require("pi-hole.log")
local permissions = require("pi-hole.ui.permissions")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

--- Handle one decoded record from Pi.
---@param evt table
function M.handle(evt)
  if not evt or type(evt) ~= "table" then
    return
  end

  if evt.type ~= "message_update" then
    log.write("debug", "RPC <- EVENT: " .. tostring(evt.type), evt)
  end

  if evt.type == "auto_retry_start" then
    log.write("warn", "Auto-retry started by Pi", evt)
    transcript.append("\n> ⏳ *Pi is retrying after a transient error...*\n")
    return
  end

  if evt.type == "compaction_start" then
    log.write("info", "Context compaction started", evt)
    transcript.append("\n> 📦 *Compacting context...*\n")
    return
  end

  if evt.type == "compaction_end" then
    log.write("info", "Context compaction finished", evt)
    return
  end

  if evt.type == "extension_error" then
    log.write("error", "Extension error", evt)
    transcript.append("\n> ❌ **Extension Error:** " .. tostring(evt.error or "unknown") .. "\n")
    return
  end

  if evt.type == "response" then
    if evt.success == false then
      transcript.append("\n> ❌ **Request Failed:** " .. tostring(evt.error or "unknown error") .. "\n")
    end
    return
  end

  if evt.type == "extension_ui_request" then
    permissions.handle_request(evt)
    return
  end

  if evt.type == "agent_start" then
    state.is_streaming = true
    state.status_message = "Pi is thinking..."
    local model_tag = format.model_display()
    transcript.append("\n### 🤖 Pi `[" .. model_tag .. "]`\n")
    return
  end

  if evt.type == "agent_settled" then
    state.is_streaming = false
    state.status_message = nil
    return
  end

  if evt.type == "message_start" then
    if evt.message and evt.message.model then
      state.current_model = evt.message.model
    end
    state.message_buffer = ""
    return
  end

  if evt.type == "tool_execution_start" then
    state.status_message = "Pi is running " .. tostring(evt.toolName or "tool") .. "..."
    local badge = format.tool_badge(evt.toolName, evt.args)
    transcript.append("\n" .. badge .. "\n")
    return
  end

  if evt.type == "tool_execution_end" then
    state.status_message = nil
    return
  end

  if evt.type == "message_update" then
    local assistant = evt.assistantMessageEvent or {}
    local kind = assistant.type or ""
    local delta = assistant.delta or ""

    if kind == "text_delta" then
      if delta ~= "" then
        transcript.append(delta)
      end
      return
    end

    if kind == "text_start" or kind == "text_end" then
      return
    end

    if kind == "toolcall_start" or kind == "toolcall_delta" or kind == "toolcall_end" then
      return
    end

    if kind:match("thinking") then
      return
    end

    return
  end

  if evt.type == "message_end" then
    transcript.append("\n")
    return
  end

  if evt.type == "error" then
    transcript.append("[pi] " .. tostring(evt.message or "error"))
    return
  end
end

--- Reset what only makes sense while Pi is running: the active run and any
--- request waiting for an answer.
function M.handle_exit()
  state.is_streaming = false
  state.status_message = nil
  state.message_buffer = ""
  permissions.discard()
end

return M
