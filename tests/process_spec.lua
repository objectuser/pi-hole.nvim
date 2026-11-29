local h = require("helpers")

local function started(fake, plugin)
  local pi, log_path = h.setup(fake, plugin)
  pi.toggle_transcript()
  h.wait_ready(pi)
  return pi, log_path
end

local function exited(pi)
  h.wait(function()
    return pi.state.job_id == nil
  end, "Pi to exit")
  -- the exit handlers run through vim.schedule
  vim.wait(50)
end

describe("when Pi exits unexpectedly", function()
  after_each(h.teardown)

  it("says so in the transcript and stops showing the run as active", function()
    local pi = started({ prompt = "crash" })
    pi.send_prompt("hello")
    exited(pi)

    local text = h.transcript(pi)
    h.contains(text, "Pi exited (code 3)")
    h.contains(text, "restarted with your next prompt")
    h.eq(false, pi.state.is_streaming)
    h.eq(nil, pi.state.status_message)
  end)

  it("drops a half-received record instead of gluing it to the next process", function()
    local pi = started({ prompt = "crash" })
    pi.send_prompt("hello")
    exited(pi)
    h.eq("", pi.state.pending)
  end)

  it("cancels a permission request that can no longer be answered", function()
    local pi = started({ prompt = "crash-permission" })
    pi.send_prompt("hello")
    exited(pi)

    h.eq(nil, pi.state.pending_ui_request)
    h.contains(h.transcript(pi), "Request cancelled: Pi exited")
    for _, key in ipairs({ "1", "2", "y", "s", "n" }) do
      h.eq(
        "",
        vim.api.nvim_buf_call(pi.state.transcript_buf, function()
          return vim.fn.maparg(key, "n")
        end),
        "key " .. key .. " should no longer be mapped"
      )
    end
  end)

  it("restarts on the next prompt and resumes the same session", function()
    local marker = vim.fn.tempname()
    local pi, log_path = started({ prompt = "crash", ["crash-once"] = marker, ["session-file"] = "/tmp/fake-1.jsonl" })
    pi.send_prompt("first")
    exited(pi)

    h.send_and_settle(pi, "second")
    h.contains(h.transcript(pi), "Restarted Pi")
    h.contains(h.transcript(pi), "Hello world")
    h.not_contains(h.transcript(pi), "parse error")

    local starts = h.fake_log(log_path, "args ")
    h.eq(2, #starts)
    h.contains(starts[1], "--name nvim")
    h.contains(starts[2], "--session /tmp/fake-1.jsonl")
    h.not_contains(starts[2], "--name")
  end)

  it("does not add --session when the command already chooses a session", function()
    local marker = vim.fn.tempname()
    local pi, log_path = h.setup({ prompt = "crash", ["crash-once"] = marker })
    local cmd = h.fake_cmd({ prompt = "crash", ["crash-once"] = marker, log = log_path })
    table.insert(cmd, "--continue")
    pi.config.rpc.cmd = cmd
    pi.toggle_transcript()
    h.wait_ready(pi)
    pi.send_prompt("first")
    exited(pi)

    h.send_and_settle(pi, "second")
    local starts = h.fake_log(log_path, "args ")
    h.not_contains(starts[2], "--session")
  end)

  it("remembers the new session file after starting a new session", function()
    local pi = started({ ["session-file"] = "/tmp/fake-2.jsonl" })
    pi.new_session()
    h.wait(function()
      return pi.state.current_session_file == "/tmp/fake-2.jsonl.new"
    end, "the session file")
  end)
end)

describe("when Pi cannot be started", function()
  after_each(h.teardown)

  it("names the program that was not found", function()
    local pi = h.setup(nil, { rpc = { cmd = { "/nonexistent/definitely-not-pi", "--mode", "rpc" } } })
    pi.send_prompt("hello")

    h.eq(nil, pi.state.job_id)
    local last = h.notifications[#h.notifications]
    h.contains(last.msg, "Failed to start Pi")
    h.contains(last.msg, "/nonexistent/definitely-not-pi")
    h.eq(vim.log.levels.ERROR, last.level)
  end)
end)

describe("when Neovim quits", function()
  -- Neovim closes a job's stdin and then terminates it, which is how Pi asks
  -- to be shut down, so the plugin needs no VimLeavePre hook of its own.
  it("lets Pi see its stdin close", function()
    local log = vim.fn.tempname()
    local result = vim
      .system({
        vim.v.progpath,
        "--headless",
        "-u",
        "NONE",
        "--cmd",
        "set rtp+=.",
        "-c",
        "luafile tests/scripts/quit_with_pi.lua",
      }, { env = { FAKE_PI_LOG = log }, timeout = 15000 })
      :wait()

    h.eq(0, result.code, result.stderr)
    h.eq({ "eof" }, h.fake_log(log, "eof"), "Pi should have seen stdin close")
  end)
end)
