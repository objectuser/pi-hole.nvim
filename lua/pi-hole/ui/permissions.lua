--- Pi's extension UI requests (permission prompts, confirmations, input),
--- rendered in the transcript and answered with keys or the prompt input.
local rpc = require("pi-hole.rpc")
local state = require("pi-hole.state")
local transcript = require("pi-hole.ui.transcript")

local M = {}

--- Remove the answer keys that a pending request installed.
local function clear_keymaps()
  local bufs = { state.transcript_buf, state.input_buf }
  for _, b in ipairs(bufs) do
    if b and vim.api.nvim_buf_is_valid(b) then
      for _, key in ipairs({ "1", "2", "3", "4", "5", "y", "s", "n" }) do
        pcall(vim.keymap.del, "n", key, { buffer = b })
      end
    end
  end
end

--- Forget the pending request without answering it, because Pi can no
--- longer receive an answer (it exited).
function M.discard()
  if not state.pending_ui_request then
    return
  end
  state.pending_ui_request = nil
  clear_keymaps()
  transcript.append("\n> ⚠️ *Request cancelled: Pi exited.*\n")
end

--- Answer the pending request and show the decision in the transcript.
---@param response table `{ value = ... }`, `{ confirmed = ... }` or `{ cancelled = true }`
function M.resolve(response)
  local req = state.pending_ui_request
  if not req then
    return
  end

  state.pending_ui_request = nil

  clear_keymaps()

  if response.cancelled then
    transcript.append("\n> *Decision:* `Cancelled`\n")
  elseif response.value ~= nil then
    transcript.append("\n> *Decision:* `" .. tostring(response.value) .. "`\n")
  elseif response.confirmed ~= nil then
    transcript.append("\n> *Decision:* `" .. (response.confirmed and "Confirmed" or "Rejected") .. "`\n")
  end

  response.type = "extension_ui_response"
  response.id = req.id
  rpc.send(response)
end

--- Handle an `extension_ui_request` record from Pi.
---@param evt table
function M.handle_request(evt)
  if not evt.id or not evt.method then
    return
  end

  if evt.method == "select" then
    state.pending_ui_request = evt
    local title = evt.title or "Permission Required"
    local lines = {
      "",
      "> ⚠️ **Permission Required:** " .. title:gsub("\n", "\n> "),
      ">",
      "> *Press a key in the transcript/prompt split to respond:*",
    }
    local options = evt.options or {}
    for i, opt in ipairs(options) do
      lines[#lines + 1] = string.format("> - **[%d]** %s", i, opt)
    end
    lines[#lines + 1] = ""
    transcript.append(table.concat(lines, "\n"))
    vim.notify("[Pi] Permission requested — check transcript split", vim.log.levels.WARN)

    local bufs = { state.transcript_buf, state.input_buf }
    for _, b in ipairs(bufs) do
      if b and vim.api.nvim_buf_is_valid(b) then
        for i, opt in ipairs(options) do
          local key = tostring(i)
          vim.keymap.set("n", key, function()
            M.resolve({ value = opt })
          end, { buffer = b, silent = true, desc = "Choose " .. opt })
        end
        vim.keymap.set("n", "y", function()
          M.resolve({ value = options[1] or "Yes" })
        end, { buffer = b, silent = true, desc = "Allow" })

        vim.keymap.set("n", "s", function()
          local opt = options[2] or options[1]
          for _, o in ipairs(options) do
            if o:match("session") then
              opt = o
              break
            end
          end
          M.resolve({ value = opt })
        end, { buffer = b, silent = true, desc = "Allow for session" })

        vim.keymap.set("n", "n", function()
          local opt = options[#options]
          for _, o in ipairs(options) do
            if o == "No" or o == "Deny" or o == "Block" then
              opt = o
              break
            end
          end
          M.resolve({ value = opt })
        end, { buffer = b, silent = true, desc = "Deny" })
      end
    end
    return
  end

  if evt.method == "confirm" then
    state.pending_ui_request = evt
    local prompt_text = (evt.title or "Confirm") .. (evt.message and ("\n> " .. evt.message) or "")
    local lines = {
      "",
      "> ⚠️ **Confirm Required:** " .. prompt_text:gsub("\n", "\n> "),
      ">",
      "> *Press `[y]` to Confirm or `[n]` to Reject in transcript/prompt split.*",
      "",
    }
    transcript.append(table.concat(lines, "\n"))
    vim.notify("[Pi] Confirmation requested — check transcript split", vim.log.levels.WARN)

    local bufs = { state.transcript_buf, state.input_buf }
    for _, b in ipairs(bufs) do
      if b and vim.api.nvim_buf_is_valid(b) then
        vim.keymap.set("n", "y", function()
          M.resolve({ confirmed = true })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "1", function()
          M.resolve({ confirmed = true })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "n", function()
          M.resolve({ confirmed = false })
        end, { buffer = b, silent = true })
        vim.keymap.set("n", "2", function()
          M.resolve({ confirmed = false })
        end, { buffer = b, silent = true })
      end
    end
    return
  end

  if evt.method == "input" or evt.method == "editor" then
    state.pending_ui_request = evt
    local prompt_text = evt.title or "Input Required"
    local lines = {
      "",
      "> 📝 **Input Required:** " .. prompt_text,
      "> *Type your answer in the prompt box below and press `<Enter>`.*",
      "",
    }
    transcript.append(table.concat(lines, "\n"))
    vim.notify("[Pi] Input requested — check prompt input", vim.log.levels.WARN)
    return
  end

  if evt.method == "notify" then
    if evt.message and evt.message ~= "" then
      local level = vim.log.levels.INFO
      if evt.notifyType == "warning" then
        level = vim.log.levels.WARN
      elseif evt.notifyType == "error" then
        level = vim.log.levels.ERROR
      end
      vim.notify("[Pi] " .. evt.message, level)
    end
    return
  end
end

--- Treat typed prompt text as the answer to a pending request, if there is one.
---@param text string
---@return boolean handled false when nothing was pending or the text is not an answer
function M.answer_pending(text)
  local req = state.pending_ui_request
  if not req then
    return false
  end

  if req.method == "input" or req.method == "editor" then
    M.resolve({ value = text })
    return true
  elseif req.method == "select" then
    local idx = tonumber(text)
    if idx and req.options and req.options[idx] then
      M.resolve({ value = req.options[idx] })
      return true
    elseif text:lower() == "y" or text:lower() == "yes" then
      M.resolve({ value = (req.options and req.options[1]) or "Yes" })
      return true
    elseif text:lower() == "s" then
      local opt = (req.options and req.options[2]) or "Yes, for this session"
      M.resolve({ value = opt })
      return true
    elseif text:lower() == "n" or text:lower() == "no" then
      M.resolve({ value = (req.options and req.options[#req.options]) or "No" })
      return true
    end
  elseif req.method == "confirm" then
    if text:lower() == "y" or text:lower() == "yes" or text == "1" then
      M.resolve({ confirmed = true })
    else
      M.resolve({ confirmed = false })
    end
    return true
  end

  return false
end

return M
