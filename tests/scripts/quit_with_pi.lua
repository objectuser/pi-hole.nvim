-- Run by shutdown_spec in a child Neovim: start the plugin against a fake Pi,
-- then quit, so the spec can observe how Pi was shut down.
package.path = vim.fn.getcwd() .. "/tests/?.lua;" .. package.path
local h = require("helpers")

local pi = require("pi-hole")
pi.setup({
  rpc = { cmd = h.fake_cmd({ log = vim.env.FAKE_PI_LOG }) },
  log = { enabled = false },
})
pi.toggle_transcript()
h.wait_ready(pi)
vim.cmd("qa!")
