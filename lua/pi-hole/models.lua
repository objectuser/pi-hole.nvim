--- Model and thinking-level selection.
local rpc = require("pi-hole.rpc")
local sessions = require("pi-hole.sessions")
local state = require("pi-hole.state")

local M = {}

--- Pick the active model from those Pi reports as available.
function M.select_model()
  rpc.ensure_session()
  rpc.send({ type = "get_available_models" }, function(res)
    if not res or not res.data or not res.data.models then
      vim.notify("[Pi] Failed to fetch available models", vim.log.levels.WARN)
      return
    end

    local models = res.data.models
    if #models == 0 then
      vim.notify("[Pi] No models available", vim.log.levels.WARN)
      return
    end

    local items = {}
    for _, m in ipairs(models) do
      local provider = m.provider or "unknown"
      local id = m.id or m.name or "unknown"
      local desc = string.format("%-14s │ %s", provider, id)
      table.insert(items, desc)
    end

    vim.schedule(function()
      vim.ui.select(items, {
        prompt = "Select Pi Model (" .. (state.current_model or "current") .. "):",
      }, function(choice, idx)
        if choice and idx and models[idx] then
          local target = models[idx]
          rpc.send({
            type = "set_model",
            provider = target.provider,
            modelId = target.id,
          }, function(set_res)
            vim.schedule(function()
              if set_res and set_res.success then
                state.current_model = target.id
                vim.notify("[Pi] Model switched to: " .. target.id, vim.log.levels.INFO)
                sessions.reload()
              else
                vim.notify("[Pi] Failed to switch model", vim.log.levels.ERROR)
              end
            end)
          end)
        end
      end)
    end)
  end)
end

--- Pick the thinking (reasoning) level.
function M.select_thinking()
  rpc.ensure_session()
  rpc.send({ type = "get_available_thinking_levels" }, function(res)
    local levels = (res and res.data and res.data.levels)
      or { "off", "minimal", "low", "medium", "high", "xhigh", "max" }
    vim.schedule(function()
      vim.ui.select(levels, {
        prompt = "Select Thinking Level (" .. (state.current_thinking_level or "medium") .. "):",
      }, function(choice)
        if choice then
          rpc.send({
            type = "set_thinking_level",
            level = choice,
          }, function(set_res)
            vim.schedule(function()
              if set_res and set_res.success then
                state.current_thinking_level = choice
                vim.notify("[Pi] Thinking level set to: " .. choice, vim.log.levels.INFO)
                sessions.reload()
              else
                vim.notify("[Pi] Failed to set thinking level", vim.log.levels.ERROR)
              end
            end)
          end)
        end
      end)
    end)
  end)
end

return M
