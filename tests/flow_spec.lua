local h = require("helpers")

describe("prompt flow", function()
  local pi, log_path

  after_each(h.teardown)

  describe("streaming a reply", function()
    before_each(function()
      pi, log_path = h.setup()
      pi.toggle_transcript()
      h.wait_ready(pi)
    end)

    it("shows the prompt, streamed text and tool badge in the transcript", function()
      pi.send_prompt("what is up")
      h.wait_transcript(pi, "Hello world")
      h.wait_settled(pi)

      local text = h.transcript(pi)
      h.contains(text, "### 👤 User\nwhat is up")
      h.contains(text, "### 🤖 Pi `[model-x (medium)]`")
      h.contains(text, "*⚡ `$ ls -la`*")
    end)

    it("sends the user request together with editor context", function()
      pi.send_prompt("what is up")
      h.wait_settled(pi)

      local prompts = h.received(log_path, "prompt")
      h.eq(1, #prompts)
      h.contains(prompts[1].message, "Context:\nrepo_root: ")
      h.contains(prompts[1].message, "User request:\nwhat is up")
    end)

    it("ignores an empty prompt", function()
      pi.send_prompt("   ")
      h.eq(0, #h.received(log_path, "prompt"))
      h.eq("Pi prompt is empty", h.notifications[#h.notifications].msg)
    end)
  end)

  describe("permission requests", function()
    before_each(function()
      pi, log_path = h.setup({ prompt = "permission" })
      pi.toggle_transcript()
      h.wait_ready(pi)
      pi.send_prompt("run it")
      h.wait(function()
        return pi.state.pending_ui_request ~= nil
      end, "permission request")
    end)

    it("lists the options in the transcript", function()
      local text = h.transcript(pi)
      h.contains(text, "**Permission Required:** Allow bash?")
      h.contains(text, "**[1]** Yes")
      h.contains(text, "**[2]** Yes, for this session")
      h.contains(text, "**[3]** No")
    end)

    it("answers with a number key and lets the run finish", function()
      h.press(pi.state.transcript_buf, "2")
      h.wait_settled(pi)
      h.wait_transcript(pi, "ack:Yes, for this session")

      h.contains(h.transcript(pi), "*Decision:* `Yes, for this session`")
      h.eq(nil, pi.state.pending_ui_request)
      h.eq(1, #h.fake_log(log_path, 'ui-answer {"value":"Yes, for this session"}'))
    end)

    it("answers with text typed into the prompt input", function()
      vim.api.nvim_buf_set_lines(pi.state.input_buf, 0, -1, false, { "n" })
      h.press(pi.state.input_buf, "<CR>")
      h.wait_settled(pi)

      h.eq(1, #h.fake_log(log_path, 'ui-answer {"value":"No"}'))
      h.eq(nil, pi.state.pending_ui_request)
    end)
  end)

  describe("confirm and input requests", function()
    it("confirms with a key", function()
      pi, log_path = h.setup({ prompt = "confirm" })
      pi.toggle_transcript()
      h.wait_ready(pi)
      pi.send_prompt("go")
      h.wait(function()
        return pi.state.pending_ui_request ~= nil
      end, "confirm request")

      h.press(pi.state.transcript_buf, "y")
      h.wait_settled(pi)
      h.eq(1, #h.fake_log(log_path, 'ui-answer {"confirmed":true}'))
    end)

    it("takes free text from the prompt input", function()
      pi, log_path = h.setup({ prompt = "input" })
      pi.toggle_transcript()
      h.wait_ready(pi)
      pi.send_prompt("go")
      h.wait(function()
        return pi.state.pending_ui_request ~= nil
      end, "input request")

      vim.api.nvim_buf_set_lines(pi.state.input_buf, 0, -1, false, { "Kevin" })
      h.press(pi.state.input_buf, "<CR>")
      h.wait_settled(pi)
      h.eq(1, #h.fake_log(log_path, 'ui-answer {"value":"Kevin"}'))
    end)
  end)
end)

describe("sessions and models", function()
  local pi

  before_each(function()
    pi = h.setup()
    pi.toggle_transcript()
    h.wait_ready(pi)
  end)

  after_each(h.teardown)

  it("redraws the history of the current session without the context preamble", function()
    pi.reload_transcript()
    h.wait_transcript(pi, "old answer")

    local text = h.transcript(pi)
    h.contains(text, "### 👤 User\nold question")
    h.not_contains(text, "Context:")
    h.contains(text, "*📖 Read `a.lua`*")
  end)

  it("switches the model and reports it", function()
    local seen = {}
    h.pick(2, seen)
    pi.select_model()
    h.wait(function()
      return pi.state.current_model == "fake/model-y"
    end, "model switch")
    h.eq("fake           │ model-x", seen[1].items[1])
  end)

  it("sets the thinking level", function()
    h.pick(3)
    pi.select_thinking()
    h.wait(function()
      return pi.state.current_thinking_level == "high"
    end, "thinking level")
  end)

  it("renames the session", function()
    vim.ui.input = function(_, on_confirm)
      on_confirm("renamed")
    end
    pi.rename_session()
    h.wait(function()
      return pi.state.current_session_name == "renamed"
    end, "rename")
  end)

  it("starts a new session and clears the transcript", function()
    pi.new_session()
    h.wait_transcript(pi, "(New Session)")
    h.eq("new session", pi.state.current_session_name)
  end)

  it("resumes a saved session of the project", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.cmd("cd " .. vim.fn.fnameescape(dir))
    local slug = "--" .. vim.fn.getcwd():gsub("^/", ""):gsub("/", "-") .. "--"
    local sessions = vim.fn.tempname()
    vim.fn.mkdir(sessions .. "/" .. slug, "p")
    local file = sessions .. "/" .. slug .. "/2025-01-01.jsonl"
    vim.fn.writefile({
      vim.json.encode({ type = "session_info", name = "older" }),
      vim.json.encode({ type = "message", message = { role = "user", content = "Context:\nUser request:\nfirst" } }),
    }, file)
    pi.config.rpc.session_dir = sessions

    local listed = pi.list_sessions()
    h.eq(1, #listed)
    h.eq("older", listed[1].name)
    h.contains(listed[1].display, "first")

    h.pick(1)
    pi.resume_session()
    h.wait(function()
      return pi.state.current_session_name == "older"
    end, "session switch")
    h.wait_transcript(pi, "old answer")
  end)
end)

describe("prompt popup", function()
  local pi, log_path

  before_each(function()
    pi, log_path = h.setup()
    pi.toggle_transcript(false)
    h.wait_ready(pi)
  end)

  after_each(h.teardown)

  it("sends the visual selection as context and clears it afterwards", function()
    vim.cmd("enew")
    vim.api.nvim_buf_set_name(0, vim.fn.tempname() .. "/sel.lua")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local a = 1", "local b = 2", "local c = 3" })
    vim.cmd("normal! ggVj")
    vim.fn.maparg("<leader>ac", "v", false, true).callback()

    h.contains(vim.api.nvim_win_get_config(pi.state.popup.win).title[1][1], "sel.lua (1-2)")
    vim.api.nvim_buf_set_lines(pi.state.popup.buf, 0, -1, false, { "explain this" })
    vim.cmd("stopinsert")
    h.press(pi.state.popup.buf, "<CR>")
    h.wait_settled(pi)

    local prompts = h.received(log_path, "prompt")
    h.eq(1, #prompts)
    local message = prompts[1].message
    h.contains(message, "selection_lines: 1-2")
    h.contains(message, "Selection:\nlocal a = 1\nlocal b = 2\n")
    h.contains(message, "User request:\nexplain this")
    h.eq(nil, pi.state.popup)
    h.eq(nil, pi.state.selection)
  end)

  it("keeps the draft when closed without sending", function()
    pi.open_prompt()
    vim.api.nvim_buf_set_lines(pi.state.popup.buf, 0, -1, false, { "draft text" })
    vim.cmd("stopinsert")
    h.press(pi.state.popup.buf, "q")

    h.eq(nil, pi.state.popup)
    h.eq("draft text", pi.state.prompt_draft)
  end)
end)
