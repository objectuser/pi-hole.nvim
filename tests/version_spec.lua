local h = require("helpers")

local function git(dir, ...)
  local out = vim
    .system(
      vim.list_extend({ "git", "-C", dir, "-c", "user.name=test", "-c", "user.email=test@example.com" }, { ... }),
      { text = true }
    )
    :wait()
  assert(out.code == 0, out.stderr)
  return vim.trim(out.stdout)
end

--- A git repository with one commit.
local function repo()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  git(dir, "init", "-q")
  vim.fn.writefile({ "one" }, dir .. "/file.txt")
  git(dir, "add", ".")
  git(dir, "commit", "-q", "-m", "first")
  return dir
end

describe("version", function()
  local version

  before_each(function()
    version = require("pi-hole.version")
  end)

  after_each(h.teardown)

  it("is the abbreviated commit of a clean checkout", function()
    local dir = repo()
    h.eq(git(dir, "rev-parse", "--short=7", "HEAD"), version.get(dir))
  end)

  it("is marked dirty when the checkout has uncommitted changes", function()
    local dir = repo()
    local clean = version.get(dir)
    vim.fn.writefile({ "two" }, dir .. "/file.txt")
    h.eq(clean .. "-dirty", version.get(dir))
  end)

  it("includes a tag when there is one", function()
    local dir = repo()
    git(dir, "tag", "-a", "v1.2", "-m", "release")
    h.eq("v1.2", version.get(dir))
  end)

  it("is nil when the plugin is not its own checkout, even inside another repo", function()
    local dir = repo()
    local inner = dir .. "/vendor/pi-hole"
    vim.fn.mkdir(inner, "p")
    h.eq(nil, version.get(inner))
  end)

  it("finds the checkout this plugin is running from", function()
    local root = version.root()
    h.eq(vim.fn.fnamemodify(h.root, ":p"):gsub("/$", ""), (root:gsub("/$", "")))
    if vim.uv.fs_stat(root .. "/.git") then
      assert(version.get():match("^[%w%.%-]+$"), "unexpected version " .. tostring(version.get()))
    end
  end)

  describe("in the transcript header", function()
    it("names the plugin and Pi above the help text", function()
      local pi = h.setup()
      local plugin = require("pi-hole.version").get() or "unknown"
      pi.toggle_transcript()
      h.wait_transcript(pi, "Pi `9.9.9-fake`")

      local lines = vim.api.nvim_buf_get_lines(pi.state.transcript_buf, 0, 7, false)
      h.eq("*pi-hole.nvim `" .. plugin .. "` · Pi `9.9.9-fake`*", lines[3])
      h.contains(lines[5], "Type a prompt below")
    end)

    it("fills in Pi's version in place once it is known", function()
      local pi = h.setup()
      pi.toggle_transcript()
      local before = vim.api.nvim_buf_line_count(pi.state.transcript_buf)
      h.wait_transcript(pi, "Pi `9.9.9-fake`")
      h.eq(before, vim.api.nvim_buf_line_count(pi.state.transcript_buf))
      h.not_contains(h.transcript(pi), "Pi `?`")
    end)

    it("says so when the plugin version is unknown", function()
      local pi = h.setup()
      require("pi-hole.version").get = function()
        return nil
      end
      pi.toggle_transcript()
      h.wait_transcript(pi, "*pi-hole.nvim `unknown` · Pi `9.9.9-fake`*")
    end)

    it("says so when Pi's version cannot be determined", function()
      local pi = h.setup(nil, { rpc = { version_cmd = { "/nonexistent/definitely-not-pi", "--version" } } })
      pi.toggle_transcript()
      h.wait_transcript(pi, "· Pi `unknown`*")
    end)

    it("is redrawn with the history", function()
      local pi = h.setup()
      pi.toggle_transcript()
      h.wait_transcript(pi, "Pi `9.9.9-fake`")
      pi.reload_transcript()
      h.wait_transcript(pi, "old answer")
      h.contains(h.transcript(pi), "Pi `9.9.9-fake`")
    end)
  end)

  describe("of Pi", function()
    it("is looked up once and shared by every caller", function()
      h.setup()
      local v = require("pi-hole.version")
      h.eq(nil, v.pi())

      local seen = {}
      v.load_pi(function(version)
        table.insert(seen, version)
      end)
      v.load_pi(function(version)
        table.insert(seen, version)
      end)
      h.wait(function()
        return #seen == 2
      end, "both callbacks")
      h.eq({ "9.9.9-fake", "9.9.9-fake" }, seen)
      h.eq("9.9.9-fake", v.pi())

      local later
      v.load_pi(function(version)
        later = version
      end)
      h.wait(function()
        return later ~= nil
      end, "a callback after it is cached")
      h.eq("9.9.9-fake", later)
    end)

    it("is false when the command cannot run", function()
      h.setup(nil, { rpc = { version_cmd = { "/nonexistent/definitely-not-pi", "--version" } } })
      local v = require("pi-hole.version")
      local result
      v.load_pi(function(version)
        result = version
      end)
      h.wait(function()
        return result ~= nil
      end, "the callback")
      h.eq(false, result)
    end)

    it("is false when the command fails", function()
      h.setup(nil, { rpc = { version_cmd = { "false" } } })
      local v = require("pi-hole.version")
      local result
      v.load_pi(function(version)
        result = version
      end)
      h.wait(function()
        return result ~= nil
      end, "the callback")
      h.eq(false, result)
    end)

    it("defaults to asking the executable of the Pi command", function()
      local pi = h.setup(nil, { rpc = { cmd = { "/nonexistent/definitely-not-pi", "--mode", "rpc" } } })
      pi.config.rpc.version_cmd = nil
      require("pi-hole.config").values.rpc.version_cmd = nil
      local v = require("pi-hole.version")
      local result
      v.load_pi(function(version)
        result = version
      end)
      h.wait(function()
        return result ~= nil
      end, "the callback")
      h.eq(false, result, "it should have tried to run the missing executable")
    end)
  end)

  it("is reported by :PiVersion together with Pi's", function()
    h.setup()
    require("pi-hole.version").get = function()
      return "abc1234"
    end
    vim.cmd("PiVersion")
    h.wait(function()
      return #h.notifications > 0
    end, "a notification")
    h.contains(h.notifications[#h.notifications].msg, "pi-hole.nvim abc1234")
    h.contains(h.notifications[#h.notifications].msg, "Pi 9.9.9-fake")
  end)

  it("is written to the log when Pi is started", function()
    local log_file = vim.fn.tempname()
    local pi = h.setup(nil, { log = { enabled = true, level = "info", file = log_file } })
    local shown = require("pi-hole.version").get()
    pi.toggle_transcript()
    h.wait_ready(pi)
    h.wait_transcript(pi, "Pi `9.9.9-fake`")
    local text = table.concat(vim.fn.readfile(log_file), "\n")
    h.contains(text, "Starting Pi")
    h.contains(text, "Pi version")
    h.contains(text, "9.9.9-fake")
    if shown then
      h.contains(text, shown)
    end
  end)
end)
