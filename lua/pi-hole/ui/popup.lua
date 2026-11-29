--- The floating "Ask Pi" prompt, aware of the cursor and visual selection.
local config = require("pi-hole.config")
local editor = require("pi-hole.context")
local format = require("pi-hole.format")
local panel = require("pi-hole.ui.panel")
local prompt = require("pi-hole.prompt")
local state = require("pi-hole.state")

local M = {}

local function close_popup(save_draft)
  local orig_win = state.popup and state.popup.orig_win
  local buf = state.popup and state.popup.buf
  if save_draft ~= false and buf and vim.api.nvim_buf_is_valid(buf) then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    state.prompt_draft = table.concat(lines, "\n")
  end
  if state.popup and state.popup.win and vim.api.nvim_win_is_valid(state.popup.win) then
    vim.api.nvim_win_close(state.popup.win, true)
  end
  state.popup = nil
  if orig_win and vim.api.nvim_win_is_valid(orig_win) then
    vim.api.nvim_set_current_win(orig_win)
  end
end

local function show_prompt_popup(orig_win)
  if state.popup and state.popup.win and vim.api.nvim_win_is_valid(state.popup.win) then
    vim.api.nvim_set_current_win(state.popup.win)
    return
  end

  local width = math.max(48, math.floor(vim.o.columns * 0.5))
  local height = math.max(3, math.floor(config.values.ui.popup_height))
  local row = math.floor(vim.o.lines * 0.65)
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  pcall(vim.api.nvim_buf_set_name, buf, "[Pi Command]")
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi_prompt", { buf = buf })

  local context = state.context or editor.capture()
  local sel = state.selection or (context and context.selection)
  local file_path = context and context.file_path or ""
  local fname = file_path ~= "" and vim.fn.fnamemodify(file_path, ":.") or "[No Name]"

  local model_tag = format.model_display()
  local title_str = string.format(" Ask Pi [%s] ", model_tag)
  if sel and sel.start_line and sel.end_line then
    if sel.start_line == sel.end_line then
      title_str = string.format(" Ask Pi [%s] │ %s (line %d) ", model_tag, fname, sel.start_line)
    else
      title_str = string.format(" Ask Pi [%s] │ %s (lines %d-%d) ", model_tag, fname, sel.start_line, sel.end_line)
    end
  elseif context and context.cursor then
    title_str = string.format(" Ask Pi [%s] │ %s (line %d) ", model_tag, fname, context.cursor[1])
  end

  if #title_str > width - 4 then
    local base_name = file_path ~= "" and vim.fn.fnamemodify(file_path, ":t") or "[No Name]"
    if sel and sel.start_line and sel.end_line then
      title_str = string.format(" Ask Pi [%s] │ %s (%d-%d) ", model_tag, base_name, sel.start_line, sel.end_line)
    else
      title_str = string.format(
        " Ask Pi [%s] │ %s:%d ",
        model_tag,
        base_name,
        context and context.cursor and context.cursor[1] or 1
      )
    end
  end

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    border = "rounded",
    title = title_str,
    title_pos = "center",
    footer = " <CR>/<C-s> Submit │ <Esc>/q Close ",
    footer_pos = "right",
    focusable = true,
    style = "minimal",
  })

  vim.api.nvim_set_option_value("wrap", true, { win = win })

  state.popup = { win = win, buf = buf, orig_win = orig_win }

  -- Restore draft text if available
  local initial_lines = { "" }
  if state.prompt_draft and state.prompt_draft ~= "" then
    initial_lines = vim.split(state.prompt_draft, "\n", { plain = true })
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, initial_lines)

  -- Place cursor at the end of the text
  local line_count = #initial_lines
  local last_col = #initial_lines[line_count]
  vim.api.nvim_win_set_cursor(win, { line_count, last_col })

  -- In Normal mode: q, <Esc>, or <C-c> closes popup and saves draft
  vim.keymap.set("n", "<Esc>", close_popup, { buffer = buf, nowait = true, silent = true, desc = "Close Pi popup" })
  vim.keymap.set("n", "q", close_popup, { buffer = buf, nowait = true, silent = true, desc = "Close Pi popup" })
  vim.keymap.set("n", "<C-c>", close_popup, { buffer = buf, nowait = true, silent = true, desc = "Close Pi popup" })
  vim.keymap.set("i", "<C-c>", close_popup, { buffer = buf, nowait = true, silent = true, desc = "Close Pi popup" })

  local function submit_popup()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n"):gsub("\n+$", "")
    state.prompt_draft = ""
    close_popup(false)
    prompt.send(text, state.selection)
  end

  vim.keymap.set("n", "<CR>", submit_popup, { buffer = buf, nowait = true, silent = true, desc = "Submit prompt" })
  vim.keymap.set("i", "<C-s>", submit_popup, { buffer = buf, nowait = true, silent = true, desc = "Submit prompt" })

  vim.api.nvim_set_current_win(win)
  vim.cmd("startinsert!")
end

--- Open the floating prompt, capturing the current selection and context.
function M.open()
  local orig_win = vim.api.nvim_get_current_win()
  state.context = editor.capture()
  state.selection = state.context.selection or state.selection
  panel.open(false)
  show_prompt_popup(orig_win)
end

return M
