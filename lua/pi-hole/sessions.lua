--- Pi sessions: listing, resuming, creating, renaming, and reloading the
--- transcript from the current session.
local config = require("pi-hole.config")
local panel = require("pi-hole.ui.panel")
local rpc = require("pi-hole.rpc")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

--- Directory where Pi stores this project's sessions.
---@return string
local function get_sessions_dir()
  local cwd = vim.fn.getcwd()
  local slug = "--" .. cwd:gsub("^/", ""):gsub("/", "-") .. "--"

  -- Priority 1: Explicit config override or --session-dir flag
  if config.values.rpc and config.values.rpc.session_dir then
    return vim.fn.expand(config.values.rpc.session_dir) .. "/" .. slug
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

--- Check Pi's answer to a command that replaces or edits the session, and
--- tell the user when it did not go through.
---@param res table|nil the response
---@param failure string what failed, e.g. "Failed to rename the session"
---@param cancelled string|nil what to say when an extension vetoed the change
---@return boolean ok
local function succeeded(res, failure, cancelled)
  if not res or not res.success then
    vim.notify("[Pi] " .. failure .. ": " .. ((res and res.error) or "unknown error"), vim.log.levels.ERROR)
    return false
  end
  if cancelled and res.data and res.data.cancelled then
    vim.notify("[Pi] " .. cancelled, vim.log.levels.WARN)
    return false
  end
  return true
end

--- Re-read Pi's state and message history and redraw the transcript.
function M.reload()
  rpc.send({ type = "get_state" }, function(res)
    if res and res.data then
      if res.data.model and res.data.model.id then
        state.current_model = res.data.model.id
      end
      if res.data.thinkingLevel then
        state.current_thinking_level = res.data.thinkingLevel
      end
      if res.data.sessionName then
        state.current_session_name = res.data.sessionName
      end
      if res.data.sessionFile then
        state.current_session_file = res.data.sessionFile
      end
    end
    rpc.send({ type = "get_messages" }, function(msg_res)
      if msg_res and msg_res.data and msg_res.data.messages then
        vim.schedule(function()
          transcript.render(msg_res.data.messages)
        end)
      end
    end)
  end)
end

--- Start a fresh Pi session.
function M.new()
  rpc.ensure_session()
  rpc.send({ type = "new_session" }, function(res)
    vim.schedule(function()
      if not succeeded(res, "Failed to start a new session", "A new session was cancelled by an extension") then
        return
      end
      state.current_session_name = "new session"
      if state.transcript_buf and vim.api.nvim_buf_is_valid(state.transcript_buf) then
        vim.api.nvim_set_option_value("modifiable", true, { buf = state.transcript_buf })
        vim.api.nvim_buf_set_lines(state.transcript_buf, 0, -1, false, transcript.header_lines("(New Session)"))
      end
      vim.notify("[Pi] Started new session", vim.log.levels.INFO)
    end)
  end)
end

--- Prompt for a new name for the current session.
function M.rename()
  rpc.ensure_session()
  vim.ui.input({
    prompt = "Rename Pi Session: ",
    default = state.current_session_name or "",
  }, function(name)
    if name and vim.trim(name) ~= "" then
      name = vim.trim(name)
      rpc.send({ type = "set_session_name", name = name }, function(res)
        vim.schedule(function()
          if not succeeded(res, "Failed to rename the session") then
            return
          end
          state.current_session_name = name
          vim.notify("[Pi] Session renamed to: " .. name, vim.log.levels.INFO)
          M.reload()
        end)
      end)
    end
  end)
end

--- List this project's saved sessions, newest first.
---@return { path: string, name: string|nil, first_prompt: string|nil, display: string }[]
function M.list()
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

--- Pick a saved session and switch to it.
function M.resume()
  rpc.ensure_session()
  local sessions = M.list()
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
      rpc.send({
        type = "switch_session",
        sessionPath = target.path,
      }, function(res)
        vim.schedule(function()
          if not succeeded(res, "Failed to switch session", "Switching session was cancelled by an extension") then
            return
          end
          if target.name then
            state.current_session_name = target.name
          end
          state.current_session_file = target.path
          vim.notify("[Pi] Switched to session: " .. (target.name or target.path), vim.log.levels.INFO)
          panel.open()
          M.reload()
        end)
      end)
    end
  end)
end

return M
