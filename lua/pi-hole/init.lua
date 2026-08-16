local M = {}

M.config = {
  keys = {
    open_transcript = "<leader>aa",
    open_prompt = "<leader>ac",
  },
  rpc = {
    cmd = { "pi", "--mode", "rpc" },
    session_name = "nvim",
  },
  ui = {
    transcript_width = 56,
    popup_height = 4,
  },
}

M.state = {
  job_id = nil,
  transcript_buf = nil,
  transcript_win = nil,
  pending = "",
  popup = nil,
}

local function merge_table(base, override)
  return vim.tbl_deep_extend("force", base, override or {})
end

local function set_buffer_options(buf)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("buflisted", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi", { buf = buf })
end

local function append_lines(buf, lines)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return
  end

  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, -1, -1, false, lines)
end

local function append_text(text)
  if not M.state.transcript_buf or not vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
    return
  end

  local lines = vim.split(text, "\n", { plain = true })
  append_lines(M.state.transcript_buf, lines)

  if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
    local last = vim.api.nvim_buf_line_count(M.state.transcript_buf)
    vim.api.nvim_win_set_cursor(M.state.transcript_win, { last, 0 })
  end
end

local function ensure_pi_session()
  if M.state.job_id and vim.fn.jobwait({ M.state.job_id }, 0)[1] == -1 then
    return true
  end

  local cmd = vim.deepcopy(M.config.rpc.cmd)
  if M.config.rpc.session_name and M.config.rpc.session_name ~= "" then
    cmd = vim.list_extend({ "pi", "--mode", "rpc", "--name", M.config.rpc.session_name }, {})
  end

  local job_id = vim.fn.jobstart(cmd, {
    stdout_buffered = false,
    stderr_buffered = false,
    stdin = "pipe",
    on_stdout = function(_, data, _)
      if data and #data > 0 then
        local chunk = table.concat(data, "\n")
        M.state.pending = (M.state.pending or "") .. chunk

        while true do
          local idx = M.state.pending:find("\n")
          if idx == nil then
            break
          end

          local record = M.state.pending:sub(1, idx - 1)
          M.state.pending = M.state.pending:sub(idx + 1)

          if record ~= "" then
            local ok, decoded = pcall(vim.json.decode, record)
            if ok then
              M.handle_rpc_event(decoded)
            else
              append_text("[pi.rpc] parse error: " .. record)
            end
          end
        end
      end
    end,
    on_stderr = function(_, data, _)
      if data then
        local text = table.concat(data, "\n")
        if text ~= "" then
          append_text("[pi.stderr] " .. text)
        end
      end
    end,
    on_exit = function(_, code, _)
      append_text("[pi] RPC process exited with code " .. tostring(code))
      M.state.job_id = nil
    end,
  })

  if job_id <= 0 then
    vim.notify("Failed to start Pi RPC process", vim.log.levels.ERROR)
    return false
  end

  M.state.job_id = job_id
  return true
end

function M.handle_rpc_event(evt)
  if not evt or type(evt) ~= "table" then
    return
  end

  if evt.type == "response" then
    if evt.success == false then
      append_text("[pi] request failed: " .. tostring(evt.error or "unknown error"))
    end
    return
  end

  if evt.type == "message_update" then
    local assistant = evt.assistantMessageEvent or {}
    local delta = assistant.delta or ""
    if assistant.type == "text_delta" and delta ~= "" then
      append_text(delta)
    elseif assistant.type == "toolcall_delta" and delta ~= "" then
      append_text(delta)
    elseif assistant.type == "thinking_delta" and delta ~= "" then
      append_text("[thinking] " .. delta)
    end
    return
  end

  if evt.type == "message_start" then
    append_text("\n[pi]\n")
    return
  end

  if evt.type == "message_end" then
    append_text("\n")
    return
  end

  if evt.type == "error" then
    append_text("[pi] " .. tostring(evt.message or "error"))
    return
  end
end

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

local function build_prompt_payload(user_text)
  local buf = vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(buf)
  local file_name = file_path ~= "" and file_path or "[unnamed]"
  local current = vim.api.nvim_win_get_cursor(0)
  local cursor_row = tostring(current[1])
  local cursor_col = tostring(current[2] + 1)

  local prompt = {
    "Context:",
    "repo_root: " .. get_repo_root(file_path),
    "file: " .. file_name,
    "cursor: " .. cursor_row .. ":" .. cursor_col,
  }

  local selection_text = ""
  local selection_range = nil

  if vim.fn.mode():sub(1, 1) == "v" or vim.fn.mode():sub(1, 1) == "V" or vim.fn.mode():sub(1, 1) == "\022" then
    local start_row = vim.fn.line("'<")
    local end_row = vim.fn.line("'>")
    local start_col = vim.fn.col("'<")
    local end_col = vim.fn.col("'>")
    selection_range = start_row .. ":" .. start_col .. "-" .. end_row .. ":" .. end_col

    local lines = vim.api.nvim_buf_get_lines(buf, start_row - 1, end_row, false)
    selection_text = table.concat(lines, "\n")

    table.insert(prompt, "selection_range: " .. selection_range)
    table.insert(prompt, "")
    table.insert(prompt, "Selection:")
    table.insert(prompt, selection_text)
    table.insert(prompt, "")
  end

  table.insert(prompt, "User request:")
  table.insert(prompt, user_text)

  return table.concat(prompt, "\n")
end

local function send_jsonl(payload)
  if not M.state.job_id then
    return false
  end

  local json = vim.json.encode(payload)
  vim.fn.chansend(M.state.job_id, json .. "\n")
  return true
end

function M.send_prompt(prompt_text)
  prompt_text = prompt_text or ""
  prompt_text = vim.trim(prompt_text)
  if prompt_text == "" then
    vim.notify("Pi prompt is empty", vim.log.levels.WARN)
    return
  end

  if not ensure_pi_session() then
    return
  end

  append_text("> " .. prompt_text)

  local payload = {
    type = "prompt",
    message = build_prompt_payload(prompt_text),
  }

  send_jsonl(payload)
end

function M.open_transcript()
  if not M.state.transcript_buf or not vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
    M.state.transcript_buf = vim.api.nvim_create_buf(false, true)
    set_buffer_options(M.state.transcript_buf)
    vim.api.nvim_buf_set_lines(M.state.transcript_buf, 0, -1, false, {
      "Pi transcript",
      "",
      "Use <leader>ac to ask Pi a question.",
      "",
    })
  end

  if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
    vim.api.nvim_set_current_win(M.state.transcript_win)
    return
  end

  vim.cmd("vsplit")
  M.state.transcript_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.state.transcript_win, M.state.transcript_buf)
  vim.api.nvim_win_set_width(M.state.transcript_win, M.config.ui.transcript_width)
  vim.api.nvim_set_option_value("number", false, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("wrap", true, { win = M.state.transcript_win })
end

local function close_popup()
  if M.state.popup and M.state.popup.win and vim.api.nvim_win_is_valid(M.state.popup.win) then
    vim.api.nvim_win_close(M.state.popup.win, true)
  end
  M.state.popup = nil
end

local function show_prompt_popup()
  if M.state.popup and M.state.popup.win and vim.api.nvim_win_is_valid(M.state.popup.win) then
    vim.api.nvim_set_current_win(M.state.popup.win)
    return
  end

  local width = math.max(40, math.floor(vim.o.columns * 0.45))
  local height = math.max(2, math.floor(M.config.ui.popup_height))
  local row = math.floor(vim.o.lines * 0.7)
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi_prompt", { buf = buf })

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    border = "single",
    focusable = true,
    style = "minimal",
  })

  vim.api.nvim_set_option_value("wrap", true, { win = win })

  M.state.popup = { win = win, buf = buf, escape_count = 0 }

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  vim.api.nvim_win_set_cursor(win, { 1, 0 })

  vim.keymap.set("i", "<Esc>", function()
    if M.state.popup and M.state.popup.escape_count == 0 then
      M.state.popup.escape_count = 1
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
      return
    end

    close_popup()
  end, { buffer = buf, nowait = true })

  vim.keymap.set("n", "<Esc>", function()
    if M.state.popup and M.state.popup.escape_count >= 1 then
      close_popup()
    end
  end, { buffer = buf, nowait = true })

  vim.keymap.set("i", "<CR>", function()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n"):gsub("\n+$", "")
    close_popup()
    M.send_prompt(text)
  end, { buffer = buf, nowait = true })

  vim.keymap.set("n", "<CR>", function()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n"):gsub("\n+$", "")
    close_popup()
    M.send_prompt(text)
  end, { buffer = buf, nowait = true })

  vim.api.nvim_set_current_win(win)
  vim.cmd("startinsert")
end

function M.open_prompt()
  M.open_transcript()
  show_prompt_popup()
end

local function setup_keymaps()
  vim.keymap.set("n", M.config.keys.open_transcript, function()
    M.open_transcript()
  end, { silent = true, desc = "Open Pi transcript" })

  vim.keymap.set("n", M.config.keys.open_prompt, function()
    M.open_prompt()
  end, { silent = true, desc = "Open Pi prompt popup" })
end

function M.setup(opts)
  M.config = merge_table(M.config, opts or {})
  M.config.keys = merge_table(M.config.keys, opts and opts.keys or {})
  M.config.rpc = merge_table(M.config.rpc, opts and opts.rpc or {})
  M.config.ui = merge_table(M.config.ui, opts and opts.ui or {})

  vim.api.nvim_create_user_command("PiOpenTranscript", function()
    M.open_transcript()
  end, {})

  vim.api.nvim_create_user_command("PiPrompt", function()
    M.open_prompt()
  end, {})

  setup_keymaps()
end

return M
