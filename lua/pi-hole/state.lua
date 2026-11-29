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
  request_callbacks = {},
  next_req_id = 1,
}

return M
