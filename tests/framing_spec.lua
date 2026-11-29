local h = require("helpers")

-- Pi speaks strict JSONL: records end with LF (an optional CR is tolerated)
-- and may be split across reads at any byte. U+2028/U+2029 are valid inside
-- JSON strings and must not be treated as line breaks.
describe("JSONL framing", function()
  local pi

  after_each(h.teardown)

  local function run_prompt(fake)
    pi = h.setup(fake)
    pi.toggle_transcript()
    h.wait_ready(pi)
    h.send_and_settle(pi, "hi")
    return h.transcript(pi)
  end

  it("reads records delivered in one piece", function()
    h.contains(run_prompt(), "Hello world")
  end)

  it("reassembles records split into single bytes", function()
    h.contains(run_prompt({ split = 1 }), "Hello world")
  end)

  it("reassembles records split mid-way through multibyte characters", function()
    h.contains(run_prompt({ split = 2, unicode = true }), "caf\u{e9}")
  end)

  it("accepts CRLF line endings", function()
    h.contains(run_prompt({ crlf = true }), "Hello world")
  end)

  it("keeps U+2028 inside a JSON string", function()
    local text = run_prompt({ unicode = true })
    h.contains(text, "w\u{2028}orld \u{1F600} caf\u{e9}")
  end)

  it("reads a multi-megabyte record promptly", function()
    pi = h.setup({ big = 4000 })
    pi.toggle_transcript()
    h.wait_ready(pi)

    local started = vim.uv.hrtime()
    pi.reload_transcript()
    h.wait(function()
      return vim.api.nvim_buf_line_count(pi.state.transcript_buf) > 60000
    end, "the large history to render", 10000)
    local elapsed_ms = (vim.uv.hrtime() - started) / 1e6
    assert(elapsed_ms < 5000, "reading a 4 MB record took " .. elapsed_ms .. " ms")
  end)

  it("reports a line that is not JSON and keeps going", function()
    local text = run_prompt({ noise = true })
    h.contains(text, "[pi.rpc] parse error: this is not json")
    h.contains(text, "Hello world")
  end)
end)
