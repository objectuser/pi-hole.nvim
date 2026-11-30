# pi-hole.nvim

An interactive Neovim plugin for pairing with [Pi](https://pi.dev) using Pi's headless RPC mode.

## Features

- **Sidebar Panel (`<leader>aa`)**: Toggle right-side Markdown transcript (60%) with an integrated prompt input box (40%).
- **Floating Command Popup (`<leader>ac`)**: Quick floating prompt box with visual selection & line-number context awareness that automatically restores window focus after submission.
- **Real-Time Token Streaming**: LLM output streams live into the Markdown buffer token-by-token with automatic scrolling.
- **Model & Reasoning Selection (`<leader>am` / `<leader>at`)**: Switch models and thinking levels dynamically inside Neovim with active tags on transcripts and popups.
- **Interactive Permissions in Transcript**: Pi tool permissions (e.g. `pi-permission-system`) are routed to the transcript buffer without disrupting your active editing buffer.
- **Session Management**:
  - **Resume Session (`<leader>ar` / `:PiSessionResume`)**: Browse and load previous sessions for your current project with full history reload.
  - **Rename Session (`<leader>as` / `:PiSessionRename`)**: Dynamically rename the active Pi session.
  - **New Session (`<leader>an` / `:PiSessionNew`)**: Reset to a clean session state.
- **Full Observability & Diagnostics (`:PiLog`)**: Detailed RPC logging to inspect background events, tool executions, auto-retries, and stderr.
- **Version Check**: The transcript header shows the plugin's git commit (with `-dirty` for uncommitted changes) and Pi's version, so you can tell what you are running.
- **Resilient to Failures**: Commands Pi rejects, never answers or cannot finish because it exited are reported instead of silently ignored. After Pi exits, the next prompt restarts it and resumes the same session.
- **Full Markdown Rendering**: Native `filetype=markdown` for syntax-highlighted code blocks, headers, and tool status.

## Requirements

- Neovim >= 0.11
- [Pi](https://pi.dev) >= 1.7 (`pi` must be on your `PATH`)

## Installation

Using [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
return {
  "objectuser/pi-hole.nvim",
  opts = {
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
      request_timeout = 30000, -- ms to wait for Pi to answer a command; 0 waits forever
      version_cmd = nil, -- command printing Pi's version; defaults to `{ cmd[1], "--version" }`
    },
    ui = {
      transcript_width = 56,
      prompt_ratio = 0.4, -- 40% prompt, 60% transcript
      popup_height = 4,
    },
    log = {
      enabled = true,
      level = "debug", -- "debug", "info", "warn", "error"
      file = vim.fn.stdpath("log") .. "/pi-hole.log",
    },
  },
  config = function(_, opts)
    require("pi-hole").setup(opts)
  end,
}
```

## Keymaps & Commands

| Keymap | Command | Description |
|---|---|---|
| `<leader>aa` | `:PiToggleTranscript` | Toggle sidebar panel (60% transcript, 40% prompt input) |
| `<leader>ac` | `:PiPrompt` | Open floating prompt popup (selection-aware) |
| `<leader>am` | `:PiModel` | Select / switch active LLM model |
| `<leader>at` | `:PiThinking` | Set reasoning / thinking level (`off`, `low`, `medium`, `high`, `max`) |
| `<leader>ar` | `:PiSessionResume` | Browse & switch to a previous project session |
| `<leader>as` | `:PiSessionRename` | Rename the current Pi session |
| `<leader>an` | `:PiSessionNew` | Start a fresh session |
| — | `:PiVersion` | Show the plugin's git version and Pi's version (also shown in the transcript header and the log) |
| — | `:PiLog` | Open the `pi-hole.log` diagnostic log file in a new tab |
| `<C-k>` / `<C-j>` | — | Switch between transcript and input in the sidebar |
| `<CR>` (Normal) / `<C-s>` | — | Submit prompt in popup or sidebar input |
| `1` / `2` / `y` / `s` / `n` | — | Respond to permission prompts in the transcript |
