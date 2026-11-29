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

--- Requests that are waiting for a response, by request id.
---@type table<string, { callback: fun(res: table), command: string, timer: userdata|nil }>
local pending = {}
local next_request_id = 1

--- Call `fn`, reporting an error instead of letting it escape into the
--- process's output handler, where it would drop the records behind it.
local function guarded(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then
    log.write("error", label .. " failed", tostring(err))
    M.handlers.on_notice("\n> ❌ **Internal Error:** " .. label .. ": " .. tostring(err) .. "\n")
  end
end

--- A synthetic failed response, for requests that never got a real one.
local function failure(command, reason, extra)
  return vim.tbl_extend("force", { type = "response", command = command, success = false, error = reason }, extra or {})
end

--- Resolve a pending request with `response`.
---@return boolean found false when the request is unknown or already settled
local function settle(id, response)
  local request = pending[id]
  if not request then
    return false
  end
  pending[id] = nil
  if request.timer then
    request.timer:stop()
    request.timer:close()
  end
  guarded("response handler for " .. request.command, request.callback, response)
  return true
end

--- Fail every request that is still waiting, e.g. because Pi exited.
local function fail_pending(reason)
  for id, request in pairs(pending) do
    settle(id, failure(request.command, reason))
  end
end

--- Send a command to Pi.
---
--- When `callback` is given it is registered under a fresh request id and
--- called exactly once: with Pi's `response` record, or with a synthetic
--- `{ success = false, error = ... }` response if Pi does not answer in time
--- (`timeout = true`), exits, or is not running.
---@param payload table the command; `id` is assigned when there is a callback
---@param callback fun(res: table)|nil
---@param opts { timeout: integer|nil }|nil `timeout` in ms; defaults to `rpc.request_timeout`, `0` waits forever
---@return boolean sent
function M.send(payload, callback, opts)
  if not state.job_id then
    log.write("warn", "Attempted to send RPC command without active job", payload)
    if callback then
      vim.schedule(function()
        guarded("response handler for " .. tostring(payload.type), callback, failure(payload.type, "Pi is not running"))
      end)
    end
    return false
  end

  local id
  if callback then
    id = "req-" .. tostring(next_request_id)
    next_request_id = next_request_id + 1
    payload.id = id

    local request = { callback = callback, command = payload.type }
    local timeout = (opts and opts.timeout) or config.values.rpc.request_timeout
    if timeout and timeout > 0 then
      request.timer = vim.uv.new_timer()
      request.timer:start(
        timeout,
        0,
        vim.schedule_wrap(function()
          local reason = "timed out after " .. timeout .. " ms"
          log.write("warn", "RPC request " .. id .. " (" .. tostring(payload.type) .. ") " .. reason)
          if settle(id, failure(payload.type, reason, { timeout = true })) then
            M.handlers.on_notice("\n> ❌ **Request Failed:** `" .. tostring(payload.type) .. "` " .. reason .. "\n")
          end
        end)
      )
    end
    pending[id] = request
  end

  log.write("debug", "RPC -> OUT", payload)
  local ok, written = pcall(vim.fn.chansend, state.job_id, vim.json.encode(payload) .. "\n")
  if not ok or written == 0 then
    log.write("error", "Failed to send command over channel", payload)
    if id then
      settle(id, failure(payload.type, "could not write to Pi"))
    end
    return false
  end
  return true
end

--- Route one decoded record: settle the request it answers, then pass it on.
local function dispatch(record)
  if type(record) ~= "table" then
    return
  end
  if record.type == "response" and record.id and not settle(record.id, record) then
    log.write("debug", "Response to an unknown or expired request", record.id)
  end
  guarded("event handler for " .. tostring(record.type), M.handlers.on_event, record)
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
              dispatch(decoded)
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
      fail_pending("Pi process exited")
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
