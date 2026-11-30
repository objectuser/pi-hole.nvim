local h = require("helpers")

local function started(fake, plugin)
  local pi, log_path = h.setup(fake, plugin)
  pi.toggle_transcript()
  h.wait_ready(pi)
  return pi, log_path
end

local function last_notification()
  return h.notifications[#h.notifications].msg
end

describe("requests that fail", function()
  after_each(h.teardown)

  it("shows a rejected prompt in the transcript and stays usable", function()
    local pi = started({ prompt = "fail" })
    pi.send_prompt("hello")
    h.wait_transcript(pi, "**Request Failed:** rejected by fake pi")
    h.eq(false, pi.state.is_streaming)
  end)

  it("does not announce a new session when Pi refuses", function()
    local pi = started({ fail = "new_session" })
    pi.reload_transcript()
    h.wait_transcript(pi, "old answer")

    pi.new_session()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Failed to start a new session")
    h.contains(last_notification(), "fake failure of new_session")
    h.contains(h.transcript(pi), "old answer")
    h.not_contains(h.transcript(pi), "(New Session)")
    h.eq("nvim", pi.state.current_session_name)
  end)

  it("does not rename the session when Pi refuses", function()
    local pi = started({ fail = "set_session_name" })
    vim.ui.input = function(_, on_confirm)
      on_confirm("renamed")
    end
    pi.rename_session()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Failed to rename the session")
    h.eq("nvim", pi.state.current_session_name)
  end)

  it("does not switch sessions when Pi refuses", function()
    local pi = started({ fail = "switch_session" })
    h.saved_session(pi, "older")
    h.pick(1)
    pi.resume_session()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Failed to switch session")
    h.eq("nvim", pi.state.current_session_name)
  end)
end)

describe("changes vetoed by an extension", function()
  after_each(h.teardown)

  it("leaves the transcript alone when a new session is cancelled", function()
    local pi = started({ cancel = "new_session" })
    pi.reload_transcript()
    h.wait_transcript(pi, "old answer")
    h.wait_transcript(pi, "Pi `9.9.9-fake`") -- the header changes once, when Pi's version arrives
    local before = h.transcript(pi)

    pi.new_session()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "A new session was cancelled by an extension")
    h.eq(before, h.transcript(pi))
  end)

  it("keeps the current session when switching is cancelled", function()
    local pi = started({ cancel = "switch_session" })
    h.saved_session(pi, "older")
    h.pick(1)
    pi.resume_session()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Switching session was cancelled by an extension")
    h.eq("nvim", pi.state.current_session_name)
  end)
end)

describe("requests that are never answered", function()
  after_each(h.teardown)

  it("time out, tell the caller and say so in the transcript", function()
    local pi = started({ silent = "get_available_models" }, { rpc = { request_timeout = 150 } })
    pi.select_model()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Failed to fetch available models")
    h.contains(h.transcript(pi), "**Request Failed:** `get_available_models` timed out after 150 ms")
  end)

  it("pass a failed response with a timeout flag to the callback", function()
    local pi = started({ silent = "get_available_models" }, { rpc = { request_timeout = 150 } })
    local rpc = require("pi-hole.rpc")
    local result
    rpc.send({ type = "get_available_models" }, function(res)
      result = res
    end)
    h.wait(function()
      return result ~= nil
    end, "the callback")

    h.eq(false, result.success)
    h.eq(true, result.timeout)
    h.eq("get_available_models", result.command)
  end)

  it("accept a per-request timeout", function()
    started({ silent = "get_available_models" }, { rpc = { request_timeout = 60000 } })
    local rpc = require("pi-hole.rpc")
    local result
    rpc.send({ type = "get_available_models" }, function(res)
      result = res
    end, { timeout = 100 })
    h.wait(function()
      return result ~= nil
    end, "the callback")
    h.eq(true, result.timeout)
  end)

  it("are not timed out when the timeout is disabled", function()
    started({ silent = "get_available_models" }, { rpc = { request_timeout = 0 } })
    local rpc = require("pi-hole.rpc")
    local result
    rpc.send({ type = "get_available_models" }, function(res)
      result = res
    end)
    vim.wait(300)
    h.eq(nil, result)
  end)

  it("fail at once when Pi exits before answering", function()
    local pi = started({ ["exit-on"] = "get_available_models" }, { rpc = { request_timeout = 60000 } })
    pi.select_model()
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")

    h.contains(last_notification(), "Failed to fetch available models")
  end)
end)

describe("requests without a running Pi", function()
  after_each(h.teardown)

  it("fail asynchronously instead of being dropped", function()
    h.setup()
    local rpc = require("pi-hole.rpc")
    local result
    local sent = rpc.send({ type = "get_state" }, function(res)
      result = res
    end)

    h.eq(false, sent)
    h.eq(nil, result, "the callback must not run before send returns")
    h.wait(function()
      return result ~= nil
    end, "the callback")
    h.eq(false, result.success)
    h.eq("Pi is not running", result.error)
  end)
end)

describe("misbehaving handlers", function()
  after_each(h.teardown)

  it("do not stop later records from being processed", function()
    local pi = started()
    local rpc = require("pi-hole.rpc")
    rpc.send({ type = "get_state" }, function()
      error("boom")
    end)
    h.send_and_settle(pi, "still there?")
    h.contains(h.transcript(pi), "Hello world")
  end)
end)

describe("prompt dispositions", function()
  after_each(h.teardown)

  it("says when a prompt was queued behind a running one", function()
    local pi = started({ prompt = "queued" })
    pi.send_prompt("later")
    h.wait_transcript(pi, "Queued")
  end)

  it("stays quiet when an extension command handled the prompt", function()
    local pi, log_path = started({ prompt = "handled" })
    pi.send_prompt("/mycommand")
    h.wait_received(log_path, "prompt")
    vim.wait(100)

    local text = h.transcript(pi)
    h.not_contains(text, "Queued")
    h.not_contains(text, "Request Failed")
    h.eq(false, pi.state.is_streaming)
  end)
end)
