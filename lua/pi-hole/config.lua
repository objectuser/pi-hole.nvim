--- Plugin configuration: defaults and user overrides.
local M = {}

M.defaults = {
  keys = {
    toggle_transcript = "<leader>aa",
    open_prompt = "<leader>ac",
    new_session = "<leader>an",
    resume_session = "<leader>ar",
    rename_session = "<leader>as",
    select_model = "<leader>am",
    select_thinking = "<leader>at",
  },
  rpc = {
    cmd = { "pi", "--mode", "rpc", "--approve" },
    session_name = "nvim",
    request_timeout = 30000, -- ms to wait for a response; 0 waits forever
    version_cmd = nil, -- prints Pi's version; defaults to `{ cmd[1], "--version" }`
  },
  ui = {
    transcript_width = 56,
    popup_height = 4,
    prompt_ratio = 0.4,
  },
  log = {
    enabled = true,
    level = "debug", -- "debug", "info", "warn", "error"
    file = vim.fn.stdpath("log") .. "/pi-hole.log",
  },
}

--- Active configuration. Replaced by `setup()`; read it through the module
--- (`config.values`) rather than caching it, so changes are picked up.
M.values = vim.deepcopy(M.defaults)

--- Merge user options over the active configuration.
---@param opts table|nil
---@return table values the resulting configuration
function M.setup(opts)
  M.values = vim.tbl_deep_extend("force", M.values, opts or {})
  return M.values
end

return M
