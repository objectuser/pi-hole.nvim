--- Transport to the `pi --mode rpc` child process: process lifecycle and
--- JSONL framing. It knows nothing about the UI; incoming records and
--- diagnostics are handed to the handlers registered with `set_handlers`.
local config = require("pi-hole.config")
local log = require("pi-hole.log")
local state = require("pi-hole.state")

local M = {}

local function noop() end

M.handlers = {
  on_event = noop, -- fun(evt: table) a decoded JSONL record from Pi
  on_notice = noop, -- fun(text: string) diagnostics to show to the user
}

--- Register the handlers for incoming records and diagnostics.
---@param handlers { on_event: fun(evt: table), on_notice: fun(text: string) }
function M.set_handlers(handlers)
  M.handlers = vim.tbl_extend("force", M.handlers, handlers)
end

--- Send a command to Pi. When `callback` is given it is registered under a
--- fresh request id and called with the matching `response` record.
---@param payload table
---@param callback fun(res: table)|nil
---@return boolean sent
function M.send(payload, callback)
  if not state.job_id then
    log.write("warn", "Attempted to send RPC command without active job", payload)
    return false
  end

  if callback then
    local req_id = "req-" .. tostring(state.next_req_id)
    state.next_req_id = state.next_req_id + 1
    payload.id = req_id
    state.request_callbacks[req_id] = callback
  end

  log.write("debug", "RPC -> OUT", payload)
  local json = vim.json.encode(payload)
  local ok = pcall(vim.fn.chansend, state.job_id, json .. "\n")
  if not ok then
    log.write("error", "Failed to send command over channel", payload)
  end
  return ok
end

--- Start the Pi process if it is not already running.
---@return boolean running
function M.ensure_session()
  if state.job_id and vim.fn.jobwait({ state.job_id }, 0)[1] == -1 then
    return true
  end

  local cmd = vim.deepcopy(config.values.rpc.cmd)
  if config.values.rpc.session_name and config.values.rpc.session_name ~= "" then
    local has_name = false
    for _, arg in ipairs(cmd) do
      if arg == "--name" or arg == "-n" then
        has_name = true
        break
      end
    end
    if not has_name then
      table.insert(cmd, "--name")
      table.insert(cmd, config.values.rpc.session_name)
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
        state.pending = (state.pending or "") .. chunk

        while true do
          local idx = state.pending:find("\n")
          if idx == nil then
            break
          end

          local record = state.pending:sub(1, idx - 1)
          state.pending = state.pending:sub(idx + 1)

          if record ~= "" then
            local ok, decoded = pcall(vim.json.decode, record)
            if ok then
              M.handlers.on_event(decoded)
            else
              log.write("error", "RPC JSON Parse Error", record)
              M.handlers.on_notice("[pi.rpc] parse error: " .. record)
            end
          end
        end
      end
    end,
    on_stderr = function(_, data, _)
      if data then
        local text = table.concat(data, "\n")
        if text ~= "" then
          log.write("warn", "RPC STDERR", text)
          M.handlers.on_notice("[pi.stderr] " .. text)
        end
      end
    end,
    on_exit = function(_, code, _)
      M.handlers.on_notice("[pi] RPC process exited with code " .. tostring(code))
      state.job_id = nil
    end,
  })

  if job_id <= 0 then
    vim.notify("Failed to start Pi RPC process", vim.log.levels.ERROR)
    return false
  end

  state.job_id = job_id
  -- Query initial model/session state from Pi
  M.send({ type = "get_state" }, function(res)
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
    end
  end)
  return true
end

return M
