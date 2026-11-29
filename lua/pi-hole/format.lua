--- Display helpers: the active-model label and one-line tool badges.
local state = require("pi-hole.state")

local M = {}

--- Short label for the active model, with the thinking level when enabled.
---@return string
function M.model_display()
  local m = state.current_model or vim.env.PI_MODEL or "pi"
  -- If model has provider/name, shorten to model name for compact display if needed
  local short_m = m:match("/([^/]+)$") or m
  if state.current_thinking_level and state.current_thinking_level ~= "off" then
    return string.format("%s (%s)", short_m, state.current_thinking_level)
  end
  return short_m
end

--- One-line Markdown badge summarising a tool call.
---@param tool_name string|nil
---@param args table|nil
---@return string
function M.tool_badge(tool_name, args)
  args = args or {}
  local name = tostring(tool_name or "tool")
  local summary = nil

  if name == "bash" then
    local cmd = args.command or ""
    cmd = cmd:gsub("\n", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #cmd > 55 then
      cmd = cmd:sub(1, 52) .. "..."
    end
    summary = string.format("⚡ `$ %s`", cmd ~= "" and cmd or "bash")
  elseif name == "read" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("📖 Read `%s`", fname)
  elseif name == "edit" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("✏️ Edit `%s`", fname)
  elseif name == "write" then
    local path = args.path or ""
    local fname = path ~= "" and vim.fn.fnamemodify(path, ":.") or "file"
    summary = string.format("📝 Write `%s`", fname)
  elseif name == "web_search" then
    local q = args.query or (args.queries and args.queries[1]) or ""
    if #q > 45 then
      q = q:sub(1, 42) .. "..."
    end
    summary = string.format("🔍 Search %s", q ~= "" and ('"' .. q .. '"') or "")
  elseif name == "fetch_content" then
    local url = args.url or (args.urls and args.urls[1]) or ""
    if #url > 45 then
      url = url:sub(1, 42) .. "..."
    end
    summary = string.format("🌐 Fetch `%s`", url ~= "" and url or "url")
  elseif name == "source_check" then
    local claim = args.claim or ""
    if #claim > 45 then
      claim = claim:sub(1, 42) .. "..."
    end
    summary = string.format("🔎 Check: %s", claim ~= "" and ('"' .. claim .. '"') or "")
  elseif name == "get_search_content" then
    summary = "📄 Get search content"
  else
    summary = string.format("🔧 `%s`", name)
  end

  return string.format("*%s*", summary)
end

return M
