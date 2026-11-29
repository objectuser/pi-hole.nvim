--- Sending a user prompt to Pi.
local editor = require("pi-hole.context")
local rpc = require("pi-hole.rpc")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

--- Echo the prompt to the transcript and send it to Pi with editor context.
---@param prompt_text string
---@param selection table|nil
function M.send(prompt_text, selection)
  prompt_text = prompt_text or ""
  prompt_text = vim.trim(prompt_text)
  if prompt_text == "" then
    vim.notify("Pi prompt is empty", vim.log.levels.WARN)
    return
  end

  if not rpc.ensure_session() then
    return
  end

  local sel = selection or state.selection
  local context = state.context or editor.capture()

  local prompt_lines = {
    "",
    "---",
    "### 👤 User",
    prompt_text,
  }
  if sel and sel.start_line and sel.end_line then
    local fname = (context and context.file_path and context.file_path ~= "")
        and vim.fn.fnamemodify(context.file_path, ":.")
      or "buffer"
    table.insert(prompt_lines, "")
    table.insert(prompt_lines, "*Selection: `" .. fname .. "` (lines " .. sel.start_line .. "-" .. sel.end_line .. ")*")
  end
  prompt_lines[#prompt_lines + 1] = ""
  transcript.append(table.concat(prompt_lines, "\n"))

  local payload = {
    type = "prompt",
    message = editor.build_prompt(prompt_text, sel, context),
  }

  if state.is_streaming then
    payload.streamingBehavior = "steer"
  end

  state.selection = nil
  state.context = nil
  rpc.send(payload, function(res)
    -- A rejected prompt is already reported in the transcript; a queued one
    -- would otherwise look like it was ignored.
    if res.success and res.data and res.data.disposition == "queued" then
      transcript.append("\n> ⏳ *Queued — Pi will pick this up when the current run finishes.*\n")
    end
  end)
end

return M
