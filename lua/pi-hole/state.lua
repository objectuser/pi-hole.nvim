--- Shared, mutable plugin state.
---
--- A single table that every module reads and writes, so it must never be
--- replaced, only mutated.

local M = {
  job_id = nil,
  transcript_buf = nil,
  transcript_win = nil,
  input_buf = nil,
  input_win = nil,
  pending = "",
  popup = nil,
  message_buffer = "",
  selection = nil,
  is_streaming = false,
  context = nil,
  status_message = nil,
  pending_ui_request = nil,
  prompt_draft = "",
  current_session_name = "nvim",
  current_session_file = nil,
  current_model = nil,
  current_thinking_level = nil,
}

--- Record what Pi reports about itself in a `get_state` response.
---@param data table the response's `data`
function M.apply_pi_state(data)
  if data.model and data.model.id then
    M.current_model = data.model.id
  end
  if data.thinkingLevel then
    M.current_thinking_level = data.thinkingLevel
  end
  if data.sessionName then
    M.current_session_name = data.sessionName
  end
  if data.sessionFile then
    M.current_session_file = data.sessionFile
  end
end

return M
