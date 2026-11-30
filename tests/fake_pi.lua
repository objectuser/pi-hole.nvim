-- A fake `pi --mode rpc` process for tests. Run it with `nvim -l`:
--
--   nvim -l tests/fake_pi.lua [--key=value | --flag ...]
--
-- It answers the RPC commands the plugin uses and streams canned events, so
-- tests can drive the real plugin end to end without a model or network.
--
-- Options:
--   --version            print a version and exit, like `pi --version`
--   --log=PATH           append the startup arguments and every received
--                        line to PATH (and "eof" when stdin closes)
--   --prompt=MODE        how to treat `prompt`: plain (default), permission,
--                        confirm, input, fail, queued, handled, hang, crash
--                        (die mid-reply, leaving a half-written record) or
--                        crash-permission (die with a permission request
--                        pending)
--   --crash-once=PATH    make the crash modes crash only the first time: the
--                        process creates PATH when it crashes, and behaves
--                        like `plain` when PATH already exists
--   --split=N            write output in pieces of N bytes
--   --crlf               end records with CRLF instead of LF
--   --noise              write a line that is not JSON to stdout at startup
--   --stderr=TEXT        write TEXT to stderr at startup
--   --unicode            include U+2028 and multibyte text in replies
--   --silent=CMD         never answer the command CMD
--   --fail=CMD           answer the command CMD with an error
--   --cancel=CMD         answer CMD with `cancelled = true` (new_session, switch_session)
--   --exit-on=CMD        exit with status 3 when CMD arrives, unanswered
--   --big=KB             make get_messages return one reply of about KB kilobytes
--   --session-file=PATH  session file reported by get_state

local opts = {}
for _, a in ipairs(arg) do
  local key, value = a:match("^%-%-([%w%-]+)=(.*)$")
  if key then
    opts[key] = value
  else
    local flag = a:match("^%-%-([%w%-]+)$")
    if flag then
      opts[flag] = true
    end
  end
end

if opts.version then
  io.stdout:write("9.9.9-fake\n")
  os.exit(0)
end

local function log(line)
  if opts.log then
    local fp = io.open(opts.log, "a")
    if fp then
      fp:write(line .. "\n")
      fp:close()
    end
  end
end

local function write(text)
  local size = tonumber(opts.split)
  if size then
    for i = 1, #text, size do
      io.stdout:write(text:sub(i, i + size - 1))
      io.stdout:flush()
      vim.uv.sleep(1)
    end
  else
    io.stdout:write(text)
    io.stdout:flush()
  end
end

local function emit(record)
  write(vim.json.encode(record) .. (opts.crlf and "\r\n" or "\n"))
end

local model_id = "fake/model-x"
local thinking = "medium"
local session_name = "nvim"
local session_file = opts["session-file"] or "/tmp/fake-session.jsonl"

local function respond(cmd, data, err)
  emit({
    id = cmd.id,
    type = "response",
    command = cmd.type,
    success = err == nil,
    data = data or vim.empty_dict(),
    error = err,
  })
end

local function text_delta(text)
  emit({ type = "message_update", assistantMessageEvent = { type = "text_delta", delta = text } })
end

local function stream_reply()
  emit({ type = "agent_start" })
  emit({ type = "message_start", message = { model = model_id } })
  text_delta("Hello ")
  text_delta(opts.unicode and "w\u{2028}orld \u{1F600} caf\u{e9}" or "world")
  emit({ type = "message_end" })
  emit({ type = "tool_execution_start", toolName = "bash", args = { command = "ls -la" } })
  emit({ type = "tool_execution_end" })
end

local handlers = {}

function handlers.get_state(cmd)
  respond(cmd, {
    model = { id = model_id, provider = "fake" },
    thinkingLevel = thinking,
    sessionName = session_name,
    sessionFile = session_file,
  })
end

function handlers.get_messages(cmd)
  local big = tonumber(opts.big)
  respond(cmd, {
    messages = big and { { role = "assistant", content = string.rep("0123456789abcdef\n", big * 64) } } or {
      { role = "user", content = "Context:\nfile: x\nUser request:\nold question" },
      {
        role = "assistant",
        model = model_id,
        content = {
          { type = "text", text = "old answer" },
          { type = "toolCall", name = "read", arguments = { path = "a.lua" } },
        },
      },
    },
  })
end

function handlers.get_available_models(cmd)
  respond(cmd, { models = { { provider = "fake", id = "model-x" }, { provider = "fake", id = "model-y" } } })
end

function handlers.get_available_thinking_levels(cmd)
  respond(cmd, { levels = { "off", "low", "high" } })
end

function handlers.set_model(cmd)
  model_id = cmd.provider .. "/" .. cmd.modelId
  respond(cmd)
end

function handlers.set_thinking_level(cmd)
  thinking = cmd.level
  respond(cmd)
end

function handlers.set_session_name(cmd)
  session_name = cmd.name
  respond(cmd)
end

function handlers.new_session(cmd)
  if opts.cancel ~= "new_session" then
    session_name = nil
    session_file = (opts["session-file"] or "/tmp/fake-session.jsonl") .. ".new"
  end
  respond(cmd, { cancelled = opts.cancel == "new_session" })
end

function handlers.switch_session(cmd)
  local cancelled = opts.cancel == "switch_session"
  if not cancelled then
    session_file = cmd.sessionPath
  end
  respond(cmd, { cancelled = cancelled })
end

function handlers.prompt(cmd)
  local mode = opts.prompt or "plain"
  if vim.startswith(mode, "crash") then
    local marker = opts["crash-once"]
    if marker and vim.uv.fs_stat(marker) then
      mode = "plain"
    else
      if marker then
        io.open(marker, "w"):close()
      end
      respond(cmd, { disposition = "started" })
      emit({ type = "agent_start" })
      text_delta("Hel")
      if mode == "crash-permission" then
        emit({
          type = "extension_ui_request",
          id = "ui-1",
          method = "select",
          title = "Allow?",
          options = { "Yes", "No" },
        })
      end
      -- die in the middle of writing a record
      write('{"type":"message_update","assistantMessageEvent":{"ty')
      os.exit(3)
    end
  end

  if mode == "hang" then
    return
  elseif mode == "fail" then
    return respond(cmd, nil, "rejected by fake pi")
  elseif mode == "queued" then
    return respond(cmd, { disposition = "queued" })
  elseif mode == "handled" then
    return respond(cmd, { disposition = "handled" })
  end

  respond(cmd, { disposition = "started" })
  stream_reply()
  if mode == "permission" then
    emit({
      type = "extension_ui_request",
      id = "ui-1",
      method = "select",
      title = "Allow bash?",
      options = { "Yes", "Yes, for this session", "No" },
    })
  elseif mode == "confirm" then
    emit({ type = "extension_ui_request", id = "ui-1", method = "confirm", title = "Proceed?", message = "really?" })
  elseif mode == "input" then
    emit({ type = "extension_ui_request", id = "ui-1", method = "input", title = "Your name?" })
  else
    emit({ type = "agent_settled" })
  end
end

local function handle_ui_response(rec)
  log("ui-answer " .. vim.json.encode({ value = rec.value, confirmed = rec.confirmed, cancelled = rec.cancelled }))
  text_delta("ack:" .. tostring(rec.value ~= nil and rec.value or rec.confirmed))
  emit({ type = "extension_ui_request", id = "ui-2", method = "notify", message = "done", notifyType = "info" })
  emit({ type = "agent_settled" })
end

log("args " .. table.concat(arg, " "))
if opts.noise then
  write("this is not json\n")
end
if opts.stderr then
  io.stderr:write(opts.stderr .. "\n")
  io.stderr:flush()
end

for line in io.stdin:lines() do
  log("recv " .. line)
  local ok, rec = pcall(vim.json.decode, line)
  if ok and type(rec) == "table" then
    if rec.type == "extension_ui_response" then
      handle_ui_response(rec)
    elseif opts["exit-on"] == rec.type then
      os.exit(3)
    elseif opts.silent == rec.type then
      -- never answer
    elseif opts.fail == rec.type then
      respond(rec, nil, "fake failure of " .. rec.type)
    elseif handlers[rec.type] then
      handlers[rec.type](rec)
    else
      respond(rec)
    end
  end
end

log("eof")
os.exit(0)
