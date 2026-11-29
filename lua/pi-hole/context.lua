--- Editor context: repo root, cursor, visual selection, and the prompt text
--- that wraps the user's request with that context.
local state = require("pi-hole.state")

local M = {}

local function get_repo_root(file_path)
  if file_path == "" then
    return vim.fn.getcwd()
  end

  local path = vim.fn.fnamemodify(file_path, ":p:h")
  local ok = vim.fn.system({ "git", "-C", path, "rev-parse", "--show-toplevel" })
  if ok and vim.v.shell_error == 0 then
    return vim.trim(ok)
  end

  return vim.fn.fnamemodify(file_path, ":p:h")
end

--- Describe the current (or last) visual selection in the current buffer.
---@return { range: string, start_line: integer, end_line: integer, text: string }|nil
function M.get_selection()
  local mode = vim.fn.mode()
  local is_visual = (mode == "v" or mode == "V" or mode == "\022" or mode == "s" or mode == "S" or mode == "\019")

  local r1, c1, r2, c2
  if is_visual then
    local pos_v = vim.fn.getpos("v")
    local pos_cur = vim.fn.getpos(".")

    r1, c1 = pos_v[2], pos_v[3]
    r2, c2 = pos_cur[2], pos_cur[3]

    if r1 > r2 or (r1 == r2 and c1 > c2) then
      r1, r2 = r2, r1
      c1, c2 = c2, c1
    end
  else
    r1 = vim.fn.line("'<")
    r2 = vim.fn.line("'>")
    c1 = vim.fn.col("'<")
    c2 = vim.fn.col("'>")
  end

  if r1 == 0 or r2 == 0 then
    return nil
  end

  local lines = vim.api.nvim_buf_get_lines(0, r1 - 1, r2, false)
  if #lines == 0 then
    return nil
  end

  if mode == "v" then
    if #lines == 1 then
      lines[1] = string.sub(lines[1], c1, c2)
    else
      lines[1] = string.sub(lines[1], c1)
      lines[#lines] = string.sub(lines[#lines], 1, c2)
    end
  end

  local text = table.concat(lines, "\n")
  return {
    range = r1 .. ":" .. c1 .. "-" .. r2 .. ":" .. c2,
    start_line = r1,
    end_line = r2,
    text = text,
  }
end

--- Snapshot the editor state (window, buffer, file, cursor, selection).
---@return table
function M.capture()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(buf)
  local cursor = vim.api.nvim_win_get_cursor(win)

  return {
    win = win,
    buf = buf,
    file_path = file_path,
    cursor = cursor,
    selection = M.get_selection(),
  }
end

--- Build the prompt text sent to Pi: editor context followed by the request.
---@return string
function M.build_prompt(user_text, selection, context)
  local editor_context = context or state.context or M.capture()
  local file_path = editor_context.file_path or vim.api.nvim_buf_get_name(editor_context.buf or 0)
  local file_name = file_path ~= "" and file_path or "[unnamed]"
  local cursor_row = tostring(editor_context.cursor[1])
  local cursor_col = tostring(editor_context.cursor[2] + 1)

  local prompt = {
    "Context:",
    "repo_root: " .. get_repo_root(file_path),
    "file: " .. file_name,
    "cursor: " .. cursor_row .. ":" .. cursor_col,
  }

  local selection_context = selection or editor_context.selection or M.get_selection()
  if selection_context then
    if selection_context.start_line and selection_context.end_line then
      table.insert(prompt, "selection_lines: " .. selection_context.start_line .. "-" .. selection_context.end_line)
    end
    table.insert(prompt, "selection_range: " .. selection_context.range)
    table.insert(prompt, "")
    table.insert(prompt, "Selection:")
    table.insert(prompt, selection_context.text)
    table.insert(prompt, "")
  end

  table.insert(prompt, "User request:")
  table.insert(prompt, user_text)

  return table.concat(prompt, "\n")
end

return M
