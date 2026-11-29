local M = {}

M.config = {
  keys = {
    toggle_transcript = "<leader>aa",
    open_prompt = "<leader>ac",
    new_session = "<leader>an",
    resume_session = "<leader>ar",
    rename_session = "<leader>as",
    select_model = "<leader>am",
    select_thinking = "<leader>at",
  },
  rpc = {
    cmd = { "pi", "--mode", "rpc", "--approve" },
    session_name = "nvim",
  },
  ui = {
    transcript_width = 56,
    popup_height = 4,
    prompt_ratio = 0.4,
  },
  log = {
    enabled = true,
    level = "debug", -- "debug", "info", "warn", "error"
    file = vim.fn.stdpath("log") .. "/pi-hole.log",
  },
}

M.state = {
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

local function log_write(level, msg, data)
  if not (M.config.log and M.config.log.enabled) then
    return
  end

  local levels_order = { debug = 1, info = 2, warn = 3, error = 4 }
  local cfg_level = (M.config.log.level or "info"):lower()
  local min_lvl = levels_order[cfg_level] or 2
  local cur_lvl = levels_order[level:lower()] or 2

  if cur_lvl < min_lvl then
    return
  end

  local ts = os.date("%Y-%m-%d %H:%M:%S")
  local entry = string.format("[%s] [%s] %s", ts, level:upper(), msg)
  if data ~= nil then
    if type(data) == "table" then
      local ok, encoded = pcall(vim.json.encode, data)
      entry = entry .. " -> " .. (ok and encoded or vim.inspect(data))
    else
      entry = entry .. " -> " .. tostring(data)
    end
  end

  local log_file = M.config.log.file or (vim.fn.stdpath("log") .. "/pi-hole.log")
  pcall(function()
    local fp = io.open(log_file, "a")
    if fp then
      fp:write(entry .. "\n")
      fp:close()
    end
  end)
end

local function merge_table(base, override)
  return vim.tbl_deep_extend("force", base, override or {})
end

local function set_buffer_options(buf)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("buflisted", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
end

local function set_input_buffer_options(buf)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("buflisted", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi_prompt", { buf = buf })
end

local function append_text(text)
  vim.schedule(function()
    if not M.state.transcript_buf or not vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
      return
    end

    if text == "" then
      return
    end

    vim.api.nvim_set_option_value("modifiable", true, { buf = M.state.transcript_buf })

    local line_count = vim.api.nvim_buf_line_count(M.state.transcript_buf)
    local last_line = vim.api.nvim_buf_get_lines(M.state.transcript_buf, line_count - 1, line_count, false)[1] or ""
    local parts = vim.split(text, "\n", { plain = true })

    parts[1] = last_line .. parts[1]
    vim.api.nvim_buf_set_lines(M.state.transcript_buf, line_count - 1, line_count, false, parts)

    if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
      local new_last = vim.api.nvim_buf_line_count(M.state.transcript_buf)
      vim.api.nvim_win_set_cursor(M.state.transcript_win, { new_last, 0 })
    end
  end)
end

local function get_sessions_dir()
  local cwd = vim.fn.getcwd()
  local slug = "--" .. cwd:gsub("^/", ""):gsub("/", "-") .. "--"

  -- Priority 1: Explicit config override or --session-dir flag
  if M.config.rpc and M.config.rpc.session_dir then
    return vim.fn.expand(M.config.rpc.session_dir) .. "/" .. slug
  end

  -- Priority 2: PI_CODING_AGENT_SESSION_DIR env var
  local env_session_dir = vim.env.PI_CODING_AGENT_SESSION_DIR
  if env_session_dir and env_session_dir ~= "" then
    return vim.fn.expand(env_session_dir) .. "/" .. slug
  end

  -- Priority 3: PI_CODING_AGENT_DIR / PI_CONFIG_DIR env var
  local env_agent_dir = vim.env.PI_CODING_AGENT_DIR or vim.env.PI_CONFIG_DIR
  if env_agent_dir and env_agent_dir ~= "" then
    return vim.fn.expand(env_agent_dir) .. "/sessions/" .. slug
  end

  -- Priority 4: Default ~/.pi/agent/sessions/
  local home = vim.fn.expand("~")
  return home .. "/.pi/agent/sessions/" .. slug
end

local function send_jsonl(payload, callback)
  if not M.state.job_id then
    log_write("warn", "Attempted to send RPC command without active job", payload)
    return false
  end

  if callback then
    local req_id = "req-" .. tostring(M.state.next_req_id)
    M.state.next_req_id = M.state.next_req_id + 1
    payload.id = req_id
    M.state.request_callbacks[req_id] = callback
  end

  log_write("debug", "RPC -> OUT", payload)
  local json = vim.json.encode(payload)
  local ok = pcall(vim.fn.chansend, M.state.job_id, json .. "\n")
  if not ok then
    log_write("error", "Failed to send command over channel", payload)
  end
  return ok
end

local function ensure_pi_session()
  if M.state.job_id and vim.fn.jobwait({ M.state.job_id }, 0)[1] == -1 then
    return true
  end

  local cmd = vim.deepcopy(M.config.rpc.cmd)
  if M.config.rpc.session_name and M.config.rpc.session_name ~= "" then
    local has_name = false
    for _, arg in ipairs(cmd) do
      if arg == "--name" or arg == "-n" then
        has_name = true
        break
      end
    end
    if not has_name then
      table.insert(cmd, "--name")
      table.insert(cmd, M.config.rpc.session_name)
    end
  end

  local job_id = vim.fn.jobstart(cmd, {
    cwd = vim.fn.getcwd(),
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
              log_write("error", "RPC JSON Parse Error", record)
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
          log_write("warn", "RPC STDERR", text)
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
  -- Query initial model/session state from Pi
  send_jsonl({ type = "get_state" }, function(res)
    if res and res.data then
      if res.data.model and res.data.model.id then
        M.state.current_model = res.data.model.id
      end
      if res.data.thinkingLevel then
        M.state.current_thinking_level = res.data.thinkingLevel
      end
      if res.data.sessionName then
        M.state.current_session_name = res.data.sessionName
      end
    end
  end)
  return true
end

local function resolve_pending_ui_request(response)
  local req = M.state.pending_ui_request
  if not req then
    return
  end

  M.state.pending_ui_request = nil

  local bufs = { M.state.transcript_buf, M.state.input_buf }
  for _, b in ipairs(bufs) do
    if b and vim.api.nvim_buf_is_valid(b) then
      pcall(vim.keymap.del, "n", "1", { buffer = b })
      pcall(vim.keymap.del, "n", "2", { buffer = b })
      pcall(vim.keymap.del, "n", "3", { buffer = b })
      pcall(vim.keymap.del, "n", "4", { buffer = b })
      pcall(vim.keymap.del, "n", "5", { buffer = b })
      pcall(vim.keymap.del, "n", "y", { buffer = b })
      pcall(vim.keymap.del, "n", "s", { buffer = b })
      pcall(vim.keymap.del, "n", "n", { buffer = b })
    end
  end

  if response.cancelled then
    append_text("\n> *Decision:* `Cancelled`\n")
  elseif response.value ~= nil then
    append_text("\n> *Decision:* `" .. tostring(response.value) .. "`\n")
  elseif response.confirmed ~= nil then
    append_text("\n> *Decision:* `" .. (response.confirmed and "Confirmed" or "Rejected") .. "`\n")
  end

  response.type = "extension_ui_response"
  response.id = req.id
  send_jsonl(response)
end

local function handle_extension_ui_request(evt)
  if not evt.id or not evt.method then
    return
  end

  if evt.method == "select" then
    M.state.pending_ui_request = evt
    local title = evt.title or "Permission Required"
    local lines = {
      "",
      "> ⚠️ **Permission Required:** " .. title:gsub("\n", "\n> "),
      ">",
      "> *Press a key in the transcript/prompt split to respond:*",
    }
    local options = evt.options or {}
    for i, opt in ipairs(options) do
      lines[#lines + 1] = string.format("> - **[%d]** %s", i, opt)
    end
    lines[#lines + 1] = ""
    append_text(table.concat(lines, "\n"))
    vim.notify("[Pi] Permission requested — check transcript split", vim.log.levels.WARN)

    local bufs = { M.state.transcript_buf, M.state.input_buf }
    for _, b in ipairs(bufs) do
      if b and vim.api.nvim_buf_is_valid(b) then
        for i, opt in ipairs(options) do
          local key = tostring(i)
          vim.keymap.set("n", key, function()
            resolve_pending_ui_request({ value = opt })
          end, { buffer = b, silent = true, desc = "Choose " .. opt })
        end
        vim.keymap.set("n", "y", function()
          resolve_pending_ui_request({ value = options[1] or "Yes" })
        end, { buffer = b, silent = true, desc = "Allow" })

        vim.keymap.set("n", "s", function()
          local opt = options[2] or options[1]
          for _, o in ipairs(options) do
            if o:match("session") then
              opt = o
              break
            end
          end
          resolve_pending_ui_request({ value = opt })
        end, { buffer = b, silent = true, desc = "Allow for session" })

        vim.keymap.set("n", "n", function()
          local opt = options[#options]
          for _, o in ipairs(options) do
            if o == "No" or o == "Deny" or o == "Block" then
              opt = o
              break
            end
          end
          resolve_pending_ui_request({ value = opt })
        end, { buffer = b, silent = true, desc = "Deny" })
      end
    end
    return
  end

  if evt.method == "confirm" then
    M.state.pending_ui_request = evt
    local prompt_text = (evt.title or "Confirm") .. (evt.message and ("\n> " .. evt.message) or "")
    local lines = {
      "",
      "> ⚠️ **Confirm Required:** " .. prompt_text:gsub("\n", "\n> "),
      ">",
      "> *Press `[y]` to Confirm or `[n]` to Reject in transcript/prompt split.*",
      "",
    }
    append_text(table.concat(lines, "\n"))
    vim.notify("[Pi] Confirmation requested — check transcript split", vim.log.levels.WARN)

    local bufs = { M.state.transcript_buf, M.state.input_buf }
    for _, b in ipairs(bufs) do
      if b and vim.api.nvim_buf_is_valid(b) then
        vim.keymap.set("n", "y", function()
          resolve_pending_ui_request({ confirmed = true })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "1", function()
          resolve_pending_ui_request({ confirmed = true })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "n", function()
          resolve_pending_ui_request({ confirmed = false })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "2", function()
          resolve_pending_ui_request({ confirmed = false })
        end, { buffer = b, silent = true })
      end
    end
    return
  end

  if evt.method == "input" or evt.method == "editor" then
    M.state.pending_ui_request = evt
    local prompt_text = evt.title or "Input Required"
    local lines = {
      "",
      "> 📝 **Input Required:** " .. prompt_text,
      "> *Type your answer in the prompt box below and press `<Enter>`.*",
      "",
    }
    append_text(table.concat(lines, "\n"))
    vim.notify("[Pi] Input requested — check prompt input", vim.log.levels.WARN)
    return
  end

  if evt.method == "notify" then
    if evt.message and evt.message ~= "" then
      local level = vim.log.levels.INFO
      if evt.notifyType == "warning" then
        level = vim.log.levels.WARN
      elseif evt.notifyType == "error" then
        level = vim.log.levels.ERROR
      end
      vim.notify("[Pi] " .. evt.message, level)
    end
    return
  end
end

local function get_model_display()
  local m = M.state.current_model or vim.env.PI_MODEL or "pi"
  -- If model has provider/name, shorten to model name for compact display if needed
  local short_m = m:match("/([^/]+)$") or m
  if M.state.current_thinking_level and M.state.current_thinking_level ~= "off" then
    return string.format("%s (%s)", short_m, M.state.current_thinking_level)
  end
  return short_m
end

local function format_tool_badge(tool_name, args)
  args = args or {}
  local name = tostring(tool_name or "tool")
  local summary = nil

  if name == "bash" then
    local cmd = args.command or ""
    cmd = cmd:gsub("\n", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #cmd > 55 then
      cmd = cmd:sub(1, 52) .. "..."
    end
    summary = string.format("⚡ `$ %s`", cmd ~= "" and cmd or "bash")
  elseif name == "read" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("📖 Read `%s`", fname)
  elseif name == "edit" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("✏️ Edit `%s`", fname)
  elseif name == "write" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("📝 Write `%s`", fname)
  elseif name == "web_search" then
    local q = args.query or (args.queries and args.queries[1]) or ""
    if #q > 45 then
      q = q:sub(1, 42) .. "..."
    end
    summary = string.format("🔍 Search %s", q ~= "" and ('"' .. q .. '"') or "")
  elseif name == "fetch_content" then
    local url = args.url or (args.urls and args.urls[1]) or ""
    if #url > 45 then
      url = url:sub(1, 42) .. "..."
    end
    summary = string.format("🌐 Fetch `%s`", url ~= "" and url or "url")
  elseif name == "source_check" then
    local claim = args.claim or ""
    if #claim > 45 then
      claim = claim:sub(1, 42) .. "..."
    end
    summary = string.format("🔎 Check: %s", claim ~= "" and ('"' .. claim .. '"') or "")
  elseif name == "get_search_content" then
    summary = "📄 Get search content"
  else
    summary = string.format("🔧 `%s`", name)
  end

  return string.format("*%s*", summary)
end

function M.handle_rpc_event(evt)
  if not evt or type(evt) ~= "table" then
    return
  end

  if evt.type ~= "message_update" then
    log_write("debug", "RPC <- EVENT: " .. tostring(evt.type), evt)
  end

  if evt.type == "auto_retry_start" then
    log_write("warn", "Auto-retry started by Pi", evt)
    append_text("\n> ⏳ *Pi is retrying after a transient error...*\n")
    return
  end

  if evt.type == "compaction_start" then
    log_write("info", "Context compaction started", evt)
    append_text("\n> 📦 *Compacting context...*\n")
    return
  end

  if evt.type == "compaction_end" then
    log_write("info", "Context compaction finished", evt)
    return
  end

  if evt.type == "extension_error" then
    log_write("error", "Extension error", evt)
    append_text("\n> ❌ **Extension Error:** " .. tostring(evt.error or "unknown") .. "\n")
    return
  end

  if evt.type == "response" then
    if evt.id and M.state.request_callbacks[evt.id] then
      local cb = M.state.request_callbacks[evt.id]
      M.state.request_callbacks[evt.id] = nil
      cb(evt)
    end
    if evt.success == false then
      append_text("\n> ❌ **Request Failed:** " .. tostring(evt.error or "unknown error") .. "\n")
    end
    return
  end

  if evt.type == "extension_ui_request" then
    handle_extension_ui_request(evt)
    return
  end

  if evt.type == "agent_start" then
    M.state.is_streaming = true
    M.state.status_message = "Pi is thinking..."
    local model_tag = get_model_display()
    append_text("\n### 🤖 Pi `[" .. model_tag .. "]`\n")
    return
  end

  if evt.type == "agent_settled" then
    M.state.is_streaming = false
    M.state.status_message = nil
    return
  end

  if evt.type == "message_start" then
    if evt.message and evt.message.model then
      M.state.current_model = evt.message.model
    end
    M.state.message_buffer = ""
    return
  end

  if evt.type == "tool_execution_start" then
    M.state.status_message = "Pi is running " .. tostring(evt.toolName or "tool") .. "..."
    local badge = format_tool_badge(evt.toolName, evt.args)
    append_text("\n" .. badge .. "\n")
    return
  end

  if evt.type == "tool_execution_end" then
    M.state.status_message = nil
    return
  end

  if evt.type == "message_update" then
    local assistant = evt.assistantMessageEvent or {}
    local kind = assistant.type or ""
    local delta = assistant.delta or ""

    if kind == "text_delta" then
      if delta ~= "" then
        append_text(delta)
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

local function get_selection_context()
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

local function capture_editor_context()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local file_path = vim.api.nvim_buf_get_name(buf)
  local cursor = vim.api.nvim_win_get_cursor(win)

  return {
    win = win,
    buf = buf,
    file_path = file_path,
    cursor = cursor,
    selection = get_selection_context(),
  }
end

local function build_prompt_payload(user_text, selection, context)
  local editor_context = context or M.state.context or capture_editor_context()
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

  local selection_context = selection or editor_context.selection or get_selection_context()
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

function M.send_prompt(prompt_text, selection)
  prompt_text = prompt_text or ""
  prompt_text = vim.trim(prompt_text)
  if prompt_text == "" then
    vim.notify("Pi prompt is empty", vim.log.levels.WARN)
    return
  end

  if not ensure_pi_session() then
    return
  end

  local sel = selection or M.state.selection
  local context = M.state.context or capture_editor_context()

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
  append_text(table.concat(prompt_lines, "\n"))

  local payload = {
    type = "prompt",
    message = build_prompt_payload(prompt_text, sel, context),
  }

  if M.state.is_streaming then
    payload.streamingBehavior = "steer"
  end

  M.state.selection = nil
  M.state.context = nil
  send_jsonl(payload)
end

function M.render_messages_to_transcript(messages)
  if not M.state.transcript_buf or not vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
    return
  end

  local model_info = get_model_display()
  local lines = {
    "# Pi Transcript — " .. (M.state.current_session_name or "Session") .. " [" .. model_info .. "]",
    "",
    "*Type a prompt below and press `<CR>` in Normal mode (or `<C-s>`).*",
    "*Use `<C-k>` / `<C-j>` to move between transcript and input.*",
    "",
  }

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
      local model_label = m.model or M.state.current_model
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
            local badge = format_tool_badge(block.name, block.arguments or block.args)
            table.insert(lines, badge)
          end
        end
      end
      table.insert(lines, "")
    end
  end

  vim.api.nvim_set_option_value("modifiable", true, { buf = M.state.transcript_buf })
  vim.api.nvim_buf_set_lines(M.state.transcript_buf, 0, -1, false, lines)

  if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
    local last = vim.api.nvim_buf_line_count(M.state.transcript_buf)
    vim.api.nvim_win_set_cursor(M.state.transcript_win, { last, 0 })
  end
end

function M.reload_transcript()
  send_jsonl({ type = "get_state" }, function(res)
    if res and res.data then
      if res.data.model and res.data.model.id then
        M.state.current_model = res.data.model.id
      end
      if res.data.thinkingLevel then
        M.state.current_thinking_level = res.data.thinkingLevel
      end
      if res.data.sessionName then
        M.state.current_session_name = res.data.sessionName
      end
      if res.data.sessionFile then
        M.state.current_session_file = res.data.sessionFile
      end
    end
    send_jsonl({ type = "get_messages" }, function(msg_res)
      if msg_res and msg_res.data and msg_res.data.messages then
        vim.schedule(function()
          M.render_messages_to_transcript(msg_res.data.messages)
        end)
      end
    end)
  end)
end

function M.new_session()
  ensure_pi_session()
  send_jsonl({ type = "new_session" }, function(res)
    vim.schedule(function()
      M.state.current_session_name = "new session"
      if M.state.transcript_buf and vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
        vim.api.nvim_set_option_value("modifiable", true, { buf = M.state.transcript_buf })
        vim.api.nvim_buf_set_lines(M.state.transcript_buf, 0, -1, false, {
          "# Pi Transcript — (New Session)",
          "",
          "*Type a prompt below and press `<CR>` in Normal mode (or `<C-s>`).*",
          "*Use `<C-k>` / `<C-j>` to move between transcript and input.*",
          "",
        })
      end
      vim.notify("[Pi] Started new session", vim.log.levels.INFO)
    end)
  end)
end

function M.rename_session()
  ensure_pi_session()
  vim.ui.input({
    prompt = "Rename Pi Session: ",
    default = M.state.current_session_name or "",
  }, function(name)
    if name and vim.trim(name) ~= "" then
      name = vim.trim(name)
      send_jsonl({ type = "set_session_name", name = name }, function(res)
        vim.schedule(function()
          M.state.current_session_name = name
          vim.notify("[Pi] Session renamed to: " .. name, vim.log.levels.INFO)
          M.reload_transcript()
        end)
      end)
    end
  end)
end

function M.list_sessions()
  local sdir = get_sessions_dir()
  if vim.fn.isdirectory(sdir) == 0 then
    return {}
  end

  local files = vim.fn.globpath(sdir, "*.jsonl", false, true)
  table.sort(files, function(a, b)
    return a > b
  end)

  local sessions = {}
  for _, fpath in ipairs(files) do
    local fname = vim.fn.fnamemodify(fpath, ":t")
    local sname = nil
    local first_prompt = nil
    local msg_count = 0

    local lines = vim.fn.readfile(fpath, "", 20)
    for _, line in ipairs(lines) do
      local ok, obj = pcall(vim.json.decode, line)
      if ok and type(obj) == "table" then
        if obj.type == "session_info" and obj.name then
          sname = obj.name
        elseif obj.type == "message" then
          local m = obj.message or {}
          if m.role == "user" and not first_prompt then
            if type(m.content) == "string" then
              first_prompt = m.content
            elseif type(m.content) == "table" and #m.content > 0 then
              first_prompt = m.content[1].text or ""
            end
            if first_prompt then
              local uidx = first_prompt:find("User request:\n")
              if uidx then
                first_prompt = first_prompt:sub(uidx + 14)
              end
              first_prompt = first_prompt:gsub("\n", " ")
              if #first_prompt > 45 then
                first_prompt = first_prompt:sub(1, 42) .. "..."
              end
            end
          end
          if m.role == "user" or m.role == "assistant" then
            msg_count = msg_count + 1
          end
        end
      end
    end

    local display =
      string.format("%-18s │ %-45s │ %s", sname or "(unnamed)", first_prompt or "(no messages)", fname:sub(1, 16))

    table.insert(sessions, {
      path = fpath,
      name = sname,
      first_prompt = first_prompt,
      display = display,
    })
  end
  return sessions
end

function M.select_model()
  ensure_pi_session()
  send_jsonl({ type = "get_available_models" }, function(res)
    if not res or not res.data or not res.data.models then
      vim.notify("[Pi] Failed to fetch available models", vim.log.levels.WARN)
      return
    end

    local models = res.data.models
    if #models == 0 then
      vim.notify("[Pi] No models available", vim.log.levels.WARN)
      return
    end

    local items = {}
    for _, m in ipairs(models) do
      local provider = m.provider or "unknown"
      local id = m.id or m.name or "unknown"
      local desc = string.format("%-14s │ %s", provider, id)
      table.insert(items, desc)
    end

    vim.schedule(function()
      vim.ui.select(items, {
        prompt = "Select Pi Model (" .. (M.state.current_model or "current") .. "):",
      }, function(choice, idx)
        if choice and idx and models[idx] then
          local target = models[idx]
          send_jsonl({
            type = "set_model",
            provider = target.provider,
            modelId = target.id,
          }, function(set_res)
            vim.schedule(function()
              if set_res and set_res.success then
                M.state.current_model = target.id
                vim.notify("[Pi] Model switched to: " .. target.id, vim.log.levels.INFO)
                M.reload_transcript()
              else
                vim.notify("[Pi] Failed to switch model", vim.log.levels.ERROR)
              end
            end)
          end)
        end
      end)
    end)
  end)
end

function M.select_thinking()
  ensure_pi_session()
  send_jsonl({ type = "get_available_thinking_levels" }, function(res)
    local levels = (res and res.data and res.data.levels)
      or { "off", "minimal", "low", "medium", "high", "xhigh", "max" }
    vim.schedule(function()
      vim.ui.select(levels, {
        prompt = "Select Thinking Level (" .. (M.state.current_thinking_level or "medium") .. "):",
      }, function(choice)
        if choice then
          send_jsonl({
            type = "set_thinking_level",
            level = choice,
          }, function(set_res)
            vim.schedule(function()
              if set_res and set_res.success then
                M.state.current_thinking_level = choice
                vim.notify("[Pi] Thinking level set to: " .. choice, vim.log.levels.INFO)
                M.reload_transcript()
              else
                vim.notify("[Pi] Failed to set thinking level", vim.log.levels.ERROR)
              end
            end)
          end)
        end
      end)
    end)
  end)
end

function M.resume_session()
  ensure_pi_session()
  local sessions = M.list_sessions()
  if #sessions == 0 then
    vim.notify("[Pi] No saved sessions found for this project", vim.log.levels.WARN)
    return
  end

  local items = {}
  for _, s in ipairs(sessions) do
    table.insert(items, s.display)
  end

  vim.ui.select(items, {
    prompt = "Resume Pi Session:",
  }, function(choice, idx)
    if choice and idx and sessions[idx] then
      local target = sessions[idx]
      send_jsonl({
        type = "switch_session",
        sessionPath = target.path,
      }, function(res)
        vim.schedule(function()
          if target.name then
            M.state.current_session_name = target.name
          end
          M.state.current_session_file = target.path
          vim.notify("[Pi] Switched to session: " .. (target.name or target.path), vim.log.levels.INFO)
          M.open_transcript()
          M.reload_transcript()
        end)
      end)
    end
  end)
end

local function setup_panel_keymaps()
  if not M.state.input_buf or not vim.api.nvim_buf_is_valid(M.state.input_buf) then
    return
  end

  local buf = M.state.input_buf

  local function submit_input()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local text = table.concat(lines, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    if text ~= "" then
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
      if M.state.pending_ui_request then
        local req = M.state.pending_ui_request
        if req.method == "input" or req.method == "editor" then
          resolve_pending_ui_request({ value = text })
          return
        elseif req.method == "select" then
          local idx = tonumber(text)
          if idx and req.options and req.options[idx] then
            resolve_pending_ui_request({ value = req.options[idx] })
            return
          elseif text:lower() == "y" or text:lower() == "yes" then
            resolve_pending_ui_request({ value = (req.options and req.options[1]) or "Yes" })
            return
          elseif text:lower() == "s" then
            local opt = (req.options and req.options[2]) or "Yes, for this session"
            resolve_pending_ui_request({ value = opt })
            return
          elseif text:lower() == "n" or text:lower() == "no" then
            resolve_pending_ui_request({ value = (req.options and req.options[#req.options]) or "No" })
            return
          end
        elseif req.method == "confirm" then
          if text:lower() == "y" or text:lower() == "yes" or text == "1" then
            resolve_pending_ui_request({ confirmed = true })
            return
          else
            resolve_pending_ui_request({ confirmed = false })
            return
          end
        end
      end
      M.send_prompt(text, M.state.selection)
    end
  end

  vim.keymap.set("n", "<CR>", submit_input, { buffer = buf, silent = true, desc = "Submit Pi prompt" })
  vim.keymap.set("i", "<C-s>", submit_input, { buffer = buf, silent = true, desc = "Submit Pi prompt" })

  vim.keymap.set("n", "<C-k>", function()
    if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
      vim.api.nvim_set_current_win(M.state.transcript_win)
    end
  end, { buffer = buf, silent = true, desc = "Jump to transcript" })

  if M.state.transcript_buf and vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
    vim.keymap.set("n", "<C-j>", function()
      if M.state.input_win and vim.api.nvim_win_is_valid(M.state.input_win) then
        vim.api.nvim_set_current_win(M.state.input_win)
        vim.cmd("startinsert")
      end
    end, { buffer = M.state.transcript_buf, silent = true, desc = "Jump to prompt input" })

    vim.keymap.set("n", "i", function()
      if M.state.input_win and vim.api.nvim_win_is_valid(M.state.input_win) then
        vim.api.nvim_set_current_win(M.state.input_win)
        vim.cmd("startinsert")
      end
    end, { buffer = M.state.transcript_buf, silent = true, desc = "Focus prompt input" })
  end
end

function M.close_transcript()
  if M.state.input_win and vim.api.nvim_win_is_valid(M.state.input_win) then
    vim.api.nvim_win_close(M.state.input_win, true)
  end
  M.state.input_win = nil

  if M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win) then
    vim.api.nvim_win_close(M.state.transcript_win, true)
  end
  M.state.transcript_win = nil
end

function M.toggle_transcript(focus_input)
  local transcript_open = M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win)
  local input_open = M.state.input_win and vim.api.nvim_win_is_valid(M.state.input_win)

  if transcript_open or input_open then
    M.close_transcript()
    return
  end

  ensure_pi_session()
  M.open_transcript(focus_input)
end

function M.open_transcript(focus_input)
  if not M.state.transcript_buf or not vim.api.nvim_buf_is_valid(M.state.transcript_buf) then
    M.state.transcript_buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, M.state.transcript_buf, "[Pi Transcript]")
    set_buffer_options(M.state.transcript_buf)
    local model_info = get_model_display()
    vim.api.nvim_buf_set_lines(M.state.transcript_buf, 0, -1, false, {
      "# Pi Transcript — " .. (M.state.current_session_name or "Session") .. " [" .. model_info .. "]",
      "",
      "*Type a prompt below and press `<CR>` in Normal mode (or `<C-s>`).*",
      "*Use `<C-k>` / `<C-j>` to move between transcript and input.*",
      "",
    })
  end

  if not M.state.input_buf or not vim.api.nvim_buf_is_valid(M.state.input_buf) then
    M.state.input_buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, M.state.input_buf, "[Pi Prompt]")
    set_input_buffer_options(M.state.input_buf)
    vim.api.nvim_buf_set_lines(M.state.input_buf, 0, -1, false, { "" })
  end

  local transcript_open = M.state.transcript_win and vim.api.nvim_win_is_valid(M.state.transcript_win)
  local input_open = M.state.input_win and vim.api.nvim_win_is_valid(M.state.input_win)

  if transcript_open and input_open then
    local cur_win = vim.api.nvim_get_current_win()
    if cur_win == M.state.input_win then
      vim.cmd("startinsert")
    else
      vim.api.nvim_set_current_win(M.state.input_win)
      vim.cmd("startinsert")
    end
    return
  end

  -- Create right vertical split for the transcript
  vim.cmd("botright vsplit")
  M.state.transcript_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.state.transcript_win, M.state.transcript_buf)
  vim.api.nvim_win_set_width(M.state.transcript_win, M.config.ui.transcript_width)
  vim.api.nvim_set_option_value("number", false, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("wrap", true, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("conceallevel", 2, { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("concealcursor", "nc", { win = M.state.transcript_win })
  vim.api.nvim_set_option_value("winfixwidth", true, { win = M.state.transcript_win })

  -- Create bottom split for input (allocated as prompt_ratio of the vertical height)
  vim.cmd("belowright split")
  M.state.input_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(M.state.input_win, M.state.input_buf)

  local total_lines = vim.o.lines - vim.o.cmdheight - (vim.o.laststatus > 0 and 1 or 0)
  local ratio = (M.config.ui and M.config.ui.prompt_ratio) or 0.4
  local input_height = math.max(3, math.floor(total_lines * ratio))
  local transcript_height = vim.api.nvim_win_get_height(M.state.transcript_win)
  if transcript_height > 0 then
    input_height = math.min(input_height, math.max(3, transcript_height - 3))
  end

  vim.api.nvim_win_set_height(M.state.input_win, input_height)
  vim.api.nvim_set_option_value("number", false, { win = M.state.input_win })
  vim.api.nvim_set_option_value("relativenumber", false, { win = M.state.input_win })
  vim.api.nvim_set_option_value("signcolumn", "no", { win = M.state.input_win })
  vim.api.nvim_set_option_value("wrap", true, { win = M.state.input_win })
  vim.api.nvim_set_option_value("winfixheight", true, { win = M.state.input_win })
  vim.api.nvim_set_option_value("winfixwidth", true, { win = M.state.input_win })
  vim.api.nvim_set_option_value("scrolloff", 0, { win = M.state.input_win })
  vim.cmd("wincmd =")

  setup_panel_keymaps()

  if focus_input ~= false then
    vim.api.nvim_set_current_win(M.state.input_win)
    vim.cmd("startinsert")
  end
end

local function close_popup(save_draft)
  local orig_win = M.state.popup and M.state.popup.orig_win
  local buf = M.state.popup and M.state.popup.buf
  if save_draft ~= false and buf and vim.api.nvim_buf_is_valid(buf) then
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    M.state.prompt_draft = table.concat(lines, "\n")
  end
  if M.state.popup and M.state.popup.win and vim.api.nvim_win_is_valid(M.state.popup.win) then
    vim.api.nvim_win_close(M.state.popup.win, true)
  end
  M.state.popup = nil
  if orig_win and vim.api.nvim_win_is_valid(orig_win) then
    vim.api.nvim_set_current_win(orig_win)
  end
end

local function show_prompt_popup(orig_win)
  if M.state.popup and M.state.popup.win and vim.api.nvim_win_is_valid(M.state.popup.win) then
    vim.api.nvim_set_current_win(M.state.popup.win)
    return
  end

  local width = math.max(48, math.floor(vim.o.columns * 0.5))
  local height = math.max(3, math.floor(M.config.ui.popup_height))
  local row = math.floor(vim.o.lines * 0.65)
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  pcall(vim.api.nvim_buf_set_name, buf, "[Pi Command]")
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pi_prompt", { buf = buf })

  local context = M.state.context or capture_editor_context()
  local sel = M.state.selection or (context and context.selection)
  local file_path = context and context.file_path or ""
  local fname = file_path ~= "" and vim.fn.fnamemodify(file_path, ":.") or "[No Name]"

  local model_tag = get_model_display()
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

  M.state.popup = { win = win, buf = buf, orig_win = orig_win }

  -- Restore draft text if available
  local initial_lines = { "" }
  if M.state.prompt_draft and M.state.prompt_draft ~= "" then
    initial_lines = vim.split(M.state.prompt_draft, "\n", { plain = true })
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
    M.state.prompt_draft = ""
    close_popup(false)
    M.send_prompt(text, M.state.selection)
  end

  vim.keymap.set("n", "<CR>", submit_popup, { buffer = buf, nowait = true, silent = true, desc = "Submit prompt" })
  vim.keymap.set("i", "<C-s>", submit_popup, { buffer = buf, nowait = true, silent = true, desc = "Submit prompt" })

  vim.api.nvim_set_current_win(win)
  vim.cmd("startinsert!")
end

function M.open_prompt()
  local orig_win = vim.api.nvim_get_current_win()
  M.state.context = capture_editor_context()
  M.state.selection = M.state.context.selection or M.state.selection
  M.open_transcript(false)
  show_prompt_popup(orig_win)
end

local function setup_keymaps()
  if M.config.keys.toggle_transcript then
    vim.keymap.set("n", M.config.keys.toggle_transcript, function()
      M.toggle_transcript()
    end, { silent = true, desc = "Toggle Pi transcript" })
  end

  if M.config.keys.open_prompt then
    vim.keymap.set({ "n", "v", "x" }, M.config.keys.open_prompt, function()
      M.state.selection = get_selection_context()
      M.state.context = capture_editor_context()
      M.open_prompt()
    end, { silent = true, desc = "Open Pi prompt popup" })
  end

  if M.config.keys.new_session then
    vim.keymap.set("n", M.config.keys.new_session, function()
      M.new_session()
    end, { silent = true, desc = "Start new Pi session" })
  end

  if M.config.keys.resume_session then
    vim.keymap.set("n", M.config.keys.resume_session, function()
      M.resume_session()
    end, { silent = true, desc = "Resume previous Pi session" })
  end

  if M.config.keys.rename_session then
    vim.keymap.set("n", M.config.keys.rename_session, function()
      M.rename_session()
    end, { silent = true, desc = "Rename current Pi session" })
  end

  if M.config.keys.select_model then
    vim.keymap.set("n", M.config.keys.select_model, function()
      M.select_model()
    end, { silent = true, desc = "Select Pi model" })
  end

  if M.config.keys.select_thinking then
    vim.keymap.set("n", M.config.keys.select_thinking, function()
      M.select_thinking()
    end, { silent = true, desc = "Select Pi thinking/reasoning level" })
  end
end

function M.view_log()
  local log_file = M.config.log.file or (vim.fn.stdpath("log") .. "/pi-hole.log")
  if vim.fn.filereadable(log_file) == 0 then
    vim.notify("[Pi] Log file is empty or does not exist yet: " .. log_file, vim.log.levels.INFO)
    return
  end
  vim.cmd("tabnew " .. vim.fn.fnameescape(log_file))
end

function M.setup(opts)
  M.config = merge_table(M.config, opts or {})
  M.config.keys = merge_table(M.config.keys, opts and opts.keys or {})
  M.config.rpc = merge_table(M.config.rpc, opts and opts.rpc or {})
  M.config.ui = merge_table(M.config.ui, opts and opts.ui or {})

  vim.api.nvim_create_user_command("PiToggleTranscript", function()
    M.toggle_transcript()
  end, {})

  vim.api.nvim_create_user_command("PiPrompt", function()
    M.open_prompt()
  end, {})

  vim.api.nvim_create_user_command("PiSessionNew", function()
    M.new_session()
  end, {})

  vim.api.nvim_create_user_command("PiSessionRename", function()
    M.rename_session()
  end, {})

  vim.api.nvim_create_user_command("PiSessionResume", function()
    M.resume_session()
  end, {})

  vim.api.nvim_create_user_command("PiModel", function()
    M.select_model()
  end, {})

  vim.api.nvim_create_user_command("PiThinking", function()
    M.select_thinking()
  end, {})

  vim.api.nvim_create_user_command("PiLog", function()
    M.view_log()
  end, {})

  setup_keymaps()
end

return M
