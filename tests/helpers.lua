-- Shared helpers for specs.
local M = {}

M.root = vim.fn.getcwd()

local original_cwd = vim.fn.getcwd()
local original_notify = vim.notify
local original_select = vim.ui.select
local original_input = vim.ui.input

--- Messages passed to `vim.notify` since the last `setup`.
M.notifications = {}

--- Assert deep equality, with a readable failure message.
function M.eq(expected, actual, message)
  if not vim.deep_equal(expected, actual) then
    error(
      string.format(
        "%sexpected: %s\n  actual: %s",
        message and (message .. "\n") or "",
        vim.inspect(expected),
        vim.inspect(actual)
      ),
      2
    )
  end
end

--- Assert that `haystack` contains the plain-text `needle`.
function M.contains(haystack, needle, message)
  if not haystack:find(needle, 1, true) then
    error(string.format("%sexpected to find: %s\nin: %s", message and (message .. "\n") or "", needle, haystack), 2)
  end
end

--- Assert that `haystack` does not contain the plain-text `needle`.
function M.not_contains(haystack, needle)
  if haystack:find(needle, 1, true) then
    error(string.format("did not expect to find: %s\nin: %s", needle, haystack), 2)
  end
end

--- Wait until `cond()` is truthy, failing the test after `timeout` ms.
function M.wait(cond, message, timeout)
  local ok = vim.wait(timeout or 3000, cond, 10)
  if not ok then
    error("timed out waiting for: " .. (message or "condition"), 2)
  end
end

--- Build the command line for the fake Pi process.
---@param fake table|nil options for tests/fake_pi.lua (`{ prompt = "fail", crlf = true }`)
function M.fake_cmd(fake)
  local cmd = { vim.v.progpath, "-l", M.root .. "/tests/fake_pi.lua" }
  local keys = vim.tbl_keys(fake or {})
  table.sort(keys)
  for _, key in ipairs(keys) do
    local value = fake[key]
    if value == true then
      table.insert(cmd, "--" .. key)
    elseif value ~= false then
      table.insert(cmd, "--" .. key .. "=" .. tostring(value))
    end
  end
  return cmd
end

local function unload_plugin()
  for name in pairs(package.loaded) do
    if name == "pi-hole" or name:match("^pi%-hole%.") then
      package.loaded[name] = nil
    end
  end
end

--- Stop the Pi process of the currently loaded plugin, if any.
--- Closes stdin, which is how Pi is asked to shut down, and only kills it
--- when it does not exit.
function M.stop_process()
  local state = package.loaded["pi-hole.state"]
  if state and state.job_id then
    pcall(vim.fn.chanclose, state.job_id, "stdin")
    local ok, result = pcall(vim.fn.jobwait, { state.job_id }, 2000)
    if not ok or result[1] == -1 then
      pcall(vim.fn.jobstop, state.job_id)
    end
    state.job_id = nil
  end
end

--- Undo everything `setup` changed. Call it from `after_each`.
function M.teardown()
  M.stop_process()
  unload_plugin()
  vim.notify = original_notify
  vim.ui.select = original_select
  vim.ui.input = original_input
  vim.cmd("silent! cd " .. vim.fn.fnameescape(original_cwd))
  vim.cmd("silent! only!")
  vim.cmd("silent! %bwipeout!")
end

--- Load a fresh copy of the plugin wired to a fake Pi process.
---@param fake table|nil options for tests/fake_pi.lua
---@param plugin table|nil extra options for `require("pi-hole").setup`
---@return table pi the plugin module
---@return string log_path file where the fake Pi records what it receives
function M.setup(fake, plugin)
  M.teardown()
  M.notifications = {}
  vim.notify = function(msg, level)
    table.insert(M.notifications, { msg = msg, level = level })
  end

  local log_path = vim.fn.tempname()
  local pi = require("pi-hole")
  pi.setup(vim.tbl_deep_extend("force", {
    rpc = {
      cmd = M.fake_cmd(vim.tbl_extend("force", { log = log_path }, fake or {})),
      version_cmd = M.fake_cmd({ version = true }),
    },
    log = { enabled = false },
  }, plugin or {}))
  return pi, log_path
end

--- Lines the fake Pi has recorded, optionally only those starting with `prefix`.
function M.fake_log(log_path, prefix)
  if vim.fn.filereadable(log_path) == 0 then
    return {}
  end
  local lines = vim.fn.readfile(log_path)
  if not prefix then
    return lines
  end
  return vim.tbl_filter(function(line)
    return vim.startswith(line, prefix)
  end, lines)
end

--- Create a saved session for the current project and point the plugin at it.
--- Changes into a fresh directory, so the project slug is unique to the test.
---@param pi table the plugin module
---@param name string the session's name
function M.saved_session(pi, name)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.cmd("cd " .. vim.fn.fnameescape(dir))
  local slug = "--" .. vim.fn.getcwd():gsub("^/", ""):gsub("/", "-") .. "--"
  local sessions = vim.fn.tempname()
  vim.fn.mkdir(sessions .. "/" .. slug, "p")
  vim.fn.writefile({
    vim.json.encode({ type = "session_info", name = name }),
    vim.json.encode({ type = "message", message = { role = "user", content = "Context:\nUser request:\nfirst" } }),
  }, sessions .. "/" .. slug .. "/2025-01-01.jsonl")
  pi.config.rpc.session_dir = sessions
end

--- Commands the fake Pi has received, decoded, optionally only of one `type`.
---@param log_path string
---@param cmd_type string|nil
---@return table[]
function M.received(log_path, cmd_type)
  local records = {}
  for _, line in ipairs(M.fake_log(log_path, "recv ")) do
    local ok, record = pcall(vim.json.decode, line:sub(#"recv " + 1))
    if ok and (not cmd_type or record.type == cmd_type) then
      table.insert(records, record)
    end
  end
  return records
end

--- The full transcript text.
function M.transcript(pi)
  if not pi.state.transcript_buf or not vim.api.nvim_buf_is_valid(pi.state.transcript_buf) then
    return ""
  end
  return table.concat(vim.api.nvim_buf_get_lines(pi.state.transcript_buf, 0, -1, false), "\n")
end

--- Wait until the transcript contains `needle`.
function M.wait_transcript(pi, needle, timeout)
  M.wait(function()
    return M.transcript(pi):find(needle, 1, true) ~= nil
  end, "transcript to contain " .. vim.inspect(needle), timeout)
end

--- Wait until the agent has finished the current run.
function M.wait_settled(pi)
  M.wait(function()
    return not pi.state.is_streaming
  end, "agent to settle")
end

local function count(text, needle)
  local n, init = 0, 1
  while true do
    local i, j = text:find(needle, init, true)
    if not i then
      return n
    end
    n, init = n + 1, j + 1
  end
end

--- Send a prompt and wait for Pi to answer it completely.
--- Waiting for the settled state alone would race the first event.
function M.send_and_settle(pi, text)
  local before = count(M.transcript(pi), "### 🤖")
  pi.send_prompt(text)
  M.wait(function()
    return count(M.transcript(pi), "### 🤖") > before and not pi.state.is_streaming
  end, "a complete reply")
end

--- Wait until the fake Pi has received a command of the given type.
function M.wait_received(log_path, cmd_type)
  M.wait(function()
    return #M.received(log_path, cmd_type) > 0
  end, "Pi to receive " .. cmd_type)
end

--- Wait until the plugin has learned the model from the freshly started Pi.
function M.wait_ready(pi)
  M.wait(function()
    return pi.state.current_model ~= nil
  end, "Pi to report its state")
end

--- Call the buffer-local normal-mode mapping `lhs` of `buf`.
function M.press(buf, lhs)
  vim.api.nvim_buf_call(buf, function()
    local map = vim.fn.maparg(lhs, "n", false, true)
    assert(map and map.callback, "no mapping for " .. lhs)
    map.callback()
  end)
end

--- Make `vim.ui.select` pick the item at `index`, recording the prompts.
function M.pick(index, seen)
  vim.ui.select = function(items, opts, on_choice)
    if seen then
      table.insert(seen, { prompt = opts.prompt, items = items })
    end
    on_choice(items[index], index)
  end
end

return M
