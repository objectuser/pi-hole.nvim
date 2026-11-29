local M = {}

local config = require("pi-hole.config")
local context = require("pi-hole.context")
local events = require("pi-hole.events")
local log = require("pi-hole.log")
local panel = require("pi-hole.ui.panel")
local popup = require("pi-hole.ui.popup")
local prompt = require("pi-hole.prompt")
local rpc = require("pi-hole.rpc")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local log_write = log.write
local send_jsonl = rpc.send
local ensure_pi_session = rpc.ensure_session
local get_selection_context = context.get_selection
local capture_editor_context = context.capture

M.config = config.values
M.state = state

rpc.set_handlers({
  on_event = events.handle,
  on_notice = transcript.append,
})

M.handle_rpc_event = events.handle
M.send_prompt = prompt.send
M.render_messages_to_transcript = transcript.render
M.close_transcript = panel.close
M.toggle_transcript = panel.toggle
M.open_transcript = panel.open
M.open_prompt = popup.open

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
        vim.api.nvim_buf_set_lines(M.state.transcript_buf, 0, -1, false, transcript.header_lines("(New Session)"))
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

M.view_log = log.view

function M.setup(opts)
  M.config = config.setup(opts)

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
    log.view()
  end, {})

  setup_keymaps()
end

return M
