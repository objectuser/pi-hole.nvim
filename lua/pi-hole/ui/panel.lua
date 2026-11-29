--- The sidebar panel: a Markdown transcript window above a prompt input
--- window, plus their keymaps.
local config = require("pi-hole.config")
local format = require("pi-hole.format")
local permissions = require("pi-hole.ui.permissions")
local prompt = require("pi-hole.prompt")
local rpc = require("pi-hole.rpc")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

local function set_input_buffer_options(buf)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi_prompt", { buf = buf })
end

local function setup_panel_keymaps()
  if not state.input_buf or not vim.api.nvim_buf_is_valid(state.input_buf) then
    return
  end

  local buf = state.input_buf

  local function submit_input()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    if text ~= "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
      if permissions.answer_pending(text) then
        return
      end
      prompt.send(text, state.selection)
    end
  end

  vim.keymap.set("n", "<CR>", submit_input, { buffer = buf, silent = true, desc = "Submit Pi prompt" })
  vim.keymap.set("i", "<C-s>", submit_input, { buffer = buf, silent = true, desc = "Submit Pi prompt" })

  vim.keymap.set("n", "<C-k>", function()
    if state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win) then
      vim.api.nvim_set_current_win(state.transcript_win)
    end
  end, { buffer = buf, silent = true, desc = "Jump to transcript" })

  if state.transcript_buf and vim.api.nvim_buf_is_valid(state.transcript_buf) then
    vim.keymap.set("n", "<C-j>", function()
      if state.input_win and vim.api.nvim_win_is_valid(state.input_win) then
        vim.api.nvim_set_current_win(state.input_win)
        vim.cmd("startinsert")
      end
    end, { buffer = state.transcript_buf, silent = true, desc = "Jump to prompt input" })

    vim.keymap.set("n", "i", function()
      if state.input_win and vim.api.nvim_win_is_valid(state.input_win) then
        vim.api.nvim_set_current_win(state.input_win)
        vim.cmd("startinsert")
      end
    end, { buffer = state.transcript_buf, silent = true, desc = "Focus prompt input" })
  end
end

--- Close the transcript and input windows.
function M.close()
  if state.input_win and vim.api.nvim_win_is_valid(state.input_win) then
    vim.api.nvim_win_close(state.input_win, true)
  end
  state.input_win = nil

  if state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win) then
    vim.api.nvim_win_close(state.transcript_win, true)
  end
  state.transcript_win = nil
end

--- Open the panel, or close it when it is already open.
function M.toggle(focus_input)
  local transcript_open = state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win)
  local input_open = state.input_win and vim.api.nvim_win_is_valid(state.input_win)

  if transcript_open or input_open then
    M.close()
    return
  end

  rpc.ensure_session()
  M.open(focus_input)
end

--- Open (or focus) the transcript/input panel.
---@param focus_input boolean|nil focus the input unless `false`
function M.open(focus_input)
  if not state.transcript_buf or not vim.api.nvim_buf_is_valid(state.transcript_buf) then
    state.transcript_buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, state.transcript_buf, "[Pi Transcript]")
    transcript.set_buffer_options(state.transcript_buf)
    local model_info = format.model_display()
    vim.api.nvim_buf_set_lines(
      state.transcript_buf,
      0,
      -1,
      false,
      transcript.header_lines((state.current_session_name or "Session") .. " [" .. model_info .. "]")
    )
  end

  if not state.input_buf or not vim.api.nvim_buf_is_valid(state.input_buf) then
    state.input_buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, state.input_buf, "[Pi Prompt]")
    set_input_buffer_options(state.input_buf)
    vim.api.nvim_buf_set_lines(state.input_buf, 0, -1, false, { "" })
  end

  local transcript_open = state.transcript_win and vim.api.nvim_win_is_valid(state.transcript_win)
  local input_open = state.input_win and vim.api.nvim_win_is_valid(state.input_win)

  if transcript_open and input_open then
    local cur_win = vim.api.nvim_get_current_win()
    if cur_win == state.input_win then
      vim.cmd("startinsert")
    else
      vim.api.nvim_set_current_win(state.input_win)
      vim.cmd("startinsert")
    end
    return
  end

  -- Create right vertical split for the transcript
  vim.cmd("botright vsplit")
  state.transcript_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.transcript_win, state.transcript_buf)
  vim.api.nvim_win_set_width(state.transcript_win, config.values.ui.transcript_width)
  vim.api.nvim_set_option_value("number", false, { win = state.transcript_win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = state.transcript_win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = state.transcript_win })
  vim.api.nvim_set_option_value("wrap", true, { win = state.transcript_win })
  vim.api.nvim_set_option_value("conceallevel", 2, { win = state.transcript_win })
  vim.api.nvim_set_option_value("concealcursor", "nc", { win = state.transcript_win })
  vim.api.nvim_set_option_value("winfixwidth", true, { win = state.transcript_win })

  -- Create bottom split for input (allocated as prompt_ratio of the vertical height)
  vim.cmd("belowright split")
  state.input_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(state.input_win, state.input_buf)

  local total_lines = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0)
  local ratio = (config.values.ui and config.values.ui.prompt_ratio) or 0.4
  local input_height = math.max(3, math.floor(total_lines * ratio))
  local transcript_height = vim.api.nvim_win_get_height(state.transcript_win)
  if transcript_height > 0 then
    input_height = math.min(input_height, math.max(3, transcript_height - 3))
  end

  vim.api.nvim_win_set_height(state.input_win, input_height)
  vim.api.nvim_set_option_value("number", false, { win = state.input_win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = state.input_win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = state.input_win })
  vim.api.nvim_set_option_value("wrap", true, { win = state.input_win })
  vim.api.nvim_set_option_value("winfixheight", true, { win = state.input_win })
  vim.api.nvim_set_option_value("winfixwidth", true, { win = state.input_win })
  vim.api.nvim_set_option_value("scrolloff", 0, { win = state.input_win })
  vim.cmd("wincmd =")

  setup_panel_keymaps()

  if focus_input ~= false then
    vim.api.nvim_set_current_win(state.input_win)
    vim.cmd("startinsert")
  end
end

return M
