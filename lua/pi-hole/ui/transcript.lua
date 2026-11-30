--- The transcript buffer: creating it, appending streamed text, and
--- re-rendering a full message history.
local format = require("pi-hole.format")
local state = require("pi-hole.state")

local M = {}

--- Apply the options used by the (Markdown) transcript buffer.
function M.set_buffer_options(buf)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("buflisted", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
end

--- Append text to the end of the transcript, following it with the cursor.
---@param text string
function M.append(text)
  vim.schedule(function()
    if not state.transcript_buf or not vim.api.nvim_buf_is_valid(state.transcript_buf) then
      return
    end

    if text == "" then
      return
    end

    vim.api.nvim_set_option_value("modifiable", true, { buf = state.transcript_buf })

    local line_count = vim.api.nvim_buf_line_count(state.transcript_buf)
    local last_line = vim.api.nvim_buf_get_lines(state.transcript_buf, line_count - 1, line_count, false)[1] or ""
    local parts = vim.split(text, "\n", { plain = true })

    parts[1] = last_line .. parts[1]
    vim.api.nvim_buf_set_lines(state.transcript_buf, line_count - 1, line_count, false, parts)

    if state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win) then
      local new_last = vim.api.nvim_buf_line_count(state.transcript_buf)
      vim.api.nvim_win_set_cursor(state.transcript_win, { new_last, 0 })
    end
  end)
end

--- The line naming the plugin and Pi versions. Starts looking up Pi's
--- version if that is not known yet, and refreshes the header when it is.
---@return string
local function versions_line()
  local version = require("pi-hole.version")
  local pi = version.pi()
  if pi == nil then
    version.load_pi(function()
      M.refresh_header()
    end)
  end
  return string.format(
    "*pi-hole.nvim `%s` · Pi `%s`*",
    version.get() or "unknown",
    pi == nil and "?" or (pi or "unknown")
  )
end

--- Header lines shown at the top of a fresh transcript.
---@param title string
---@return string[]
function M.header_lines(title)
  return {
    "# Pi Transcript — " .. title,
    "",
    versions_line(),
    "",
    "*Type a prompt below and press `<CR>` in Normal mode (or `<C-s>`).*",
    "*Use `<C-k>` / `<C-j>` to move between transcript and input.*",
    "",
  }
end

--- Update the versions line of the transcript header in place.
function M.refresh_header()
  local buf = state.transcript_buf
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local current = vim.api.nvim_buf_get_lines(buf, 2, 3, false)[1]
  if current and vim.startswith(current, "*pi-hole.nvim") then
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { versions_line() })
  end
end

--- Replace the transcript with the given message history.
---@param messages table[]|nil
function M.render(messages)
  if not state.transcript_buf or not vim.api.nvim_buf_is_valid(state.transcript_buf) then
    return
  end

  local model_info = format.model_display()
  local lines = M.header_lines((state.current_session_name or "Session") .. " [" .. model_info .. "]")

  for _, m in ipairs(messages or {}) do
    if m.role == "user" then
      table.insert(lines, "---")
      table.insert(lines, "### 👤 User")
      local text = ""
      if type(m.content) == "string" then
        text = m.content
      elseif type(m.content) == "table" then
        for _, block in ipairs(m.content) do
          if block.type == "text" then
            text = text .. (block.text or "")
          end
        end
      end
      -- Strip out internal context preamble if present
      local user_req_idx = text:find("User request:\n")
      if user_req_idx then
        text = text:sub(user_req_idx + 14)
      end
      for _, line in ipairs(vim.split(text, "\n", { plain = true })) do
        table.insert(lines, line)
      end
      table.insert(lines, "")
    elseif m.role == "assistant" then
      local model_label = m.model or state.current_model
      if model_label then
        local short_name = model_label:match("/([^/]+)$") or model_label
        table.insert(lines, "### 🤖 Pi `[" .. short_name .. "]`")
      else
        table.insert(lines, "### 🤖 Pi")
      end
      if type(m.content) == "string" then
        for _, line in ipairs(vim.split(m.content, "\n", { plain = true })) do
          table.insert(lines, line)
        end
      elseif type(m.content) == "table" then
        for _, block in ipairs(m.content) do
          if block.type == "text" and block.text and block.text ~= "" then
            for _, line in ipairs(vim.split(block.text, "\n", { plain = true })) do
              table.insert(lines, line)
            end
          elseif block.type == "toolCall" then
            local badge = format.tool_badge(block.name, block.arguments or block.args)
            table.insert(lines, badge)
          end
        end
      end
      table.insert(lines, "")
    end
  end

  vim.api.nvim_set_option_value("modifiable", true, { buf = state.transcript_buf })
  vim.api.nvim_buf_set_lines(state.transcript_buf, 0, -1, false, lines)

  if state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win) then
    local last = vim.api.nvim_buf_line_count(state.transcript_buf)
    vim.api.nvim_win_set_cursor(state.transcript_win, { last, 0 })
  end
end

return M
