# pi-hole.nvim

A lightweight Neovim plugin for sending prompts to Pi over Pi's RPC mode.

Features:
- right-side transcript split
- quick prompt popup
- file + selection context included in the prompt payload
- configurable keymaps
- transparent use of Pi's JSONL RPC protocol

## Installation

Using lazy.nvim:

```lua
{
  dir = "/Users/Kevin/Projects/pi-hole/pi-hole.nvim",
  name = "pi-hole.nvim",
  config = function()
    require("pi-hole").setup({
      keys = {
        open_transcript = "<leader>aa",
        open_prompt = "<leader>ac",
      },
    })
  end,
}
```

Or with a local runtime path:

```bash
mkdir -p ~/.config/nvim/lua
ln -s /Users/Kevin/Projects/pi-hole/pi-hole.nvim ~/.config/nvim/pi-hole.nvim
```

Then in your `init.lua`:

```lua
require("pi-hole").setup()
```

## Usage

- `<leader>aa`: open or focus the Pi transcript panel
- `<leader>ac`: open the prompt popup

The popup sends the current prompt to Pi via RPC and appends it to the transcript.
If a visual selection is active, the selected text and range are included in the prompt context.

## Configuration

```lua
require("pi-hole").setup({
  keys = {
    open_transcript = "<leader>aa",
    open_prompt = "<leader>ac",
  },
  rpc = {
    cmd = { "pi", "--mode", "rpc" },
    session_name = "nvim",
  },
  ui = {
    transcript_width = 56,
    popup_height = 4,
  },
})
```

## Notes

This plugin follows Pi's RPC protocol requirements:
- JSONL payloads over stdin/stdout
- newline-delimited records only
- prompt payloads are plain strings sent as `{"type":"prompt","message":"..."}`
- editor context is embedded in the message so the model sees repository/file/range metadata

## Status

This is a working MVP plugin skeleton intended to be extended to support:
- markdown rendering in the transcript
- streaming assistant output
- richer session restoration
- command history
- better popup cancel logic
- session-specific transcripts
