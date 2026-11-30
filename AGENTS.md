# Agent Guidelines for pi-hole.nvim

## Project Overview
`pi-hole.nvim` is a Neovim plugin for pairing with the [Pi coding agent](https://pi.dev) via its headless JSONL RPC interface (`pi --mode rpc --approve`).

---

## Build & Test Commands
- **Headless Syntax & Load Check**:
  ```bash
  nvim --headless -u NONE --cmd "set rtp+=." -c "lua require('pi-hole')" -c "q"
  ```
- **Tests** (dependency-free runner; see `tests/`):
  ```bash
  make test                          # all specs
  make test SPEC=tests/flow_spec.lua # one spec file
  ```
  Specs drive the real plugin against `tests/fake_pi.lua`, a stand-in for
  `pi --mode rpc` that runs under `nvim -l`. Add a fake option there to
  simulate new protocol behaviour (failures, silence, crashes) rather than
  mocking inside the plugin.
- **Code Formatting (Stylua, if installed)**:
  ```bash
  stylua --check lua/ plugin/ tests/
  stylua lua/ plugin/ tests/
  ```
- **All checks**: `make check` (format check and load check).

---

## Code Style & Architecture Guidelines

### Lua & Neovim Plugin Conventions
- **Module Structure**:
  - `lua/pi-hole/init.lua` is the thin public entry point (`setup()` and the public API). Implementation lives in submodules.
  - Expose plugin loader hooks in `plugin/pi-hole.lua`.
  - Maintain public API functions under each module's table `M` and private helpers as local functions (`local function foo()`).
  - Modules under `lua/pi-hole/`:
    - `config` (defaults and `config.values`), `state` (shared mutable table, never replaced), `log`, `version` (git version of the plugin checkout, and Pi's from `pi --version`).
    - `rpc` (process lifecycle and JSONL transport; knows nothing about the UI, so incoming records and diagnostics reach it through `set_handlers`), `events` (dispatch of Pi records).
    - `context` (editor context and prompt text), `prompt` (sending a prompt), `format` (model label and tool badges).
    - `sessions`, `models`, `commands`, `keymaps`.
    - `ui/transcript`, `ui/panel`, `ui/popup`, `ui/permissions`.
  - Read configuration through `config.values` at call time rather than caching it, since `setup()` replaces it.
  - Avoid load-time `require` cycles: lower layers (`rpc`, `state`, `config`, `log`) must not require the UI.
- **Neovim API Usage**:
  - Prefer `vim.api.nvim_*` functions over legacy Vimscript wrappers (`vim.cmd`) where appropriate.
  - Use `vim.schedule()` whenever interacting with Neovim buffers/windows from asynchronous callbacks (`jobstart` `on_stdout`, `on_stderr`, or timer callbacks).
  - Use `vim.api.nvim_set_option_value()` rather than deprecated `vim.api.nvim_buf_set_option()` / `vim.api.nvim_win_set_option()`.
  - Safely guard window and buffer operations with `vim.api.nvim_buf_is_valid()` and `vim.api.nvim_win_is_valid()`.
- **Formatting**:
  - Indentation: tabs or 2 spaces (consistent with existing repo style).
  - Wrap lines thoughtfully; avoid excessively long single-line string concatenations.
  - Document public helper functions with brief annotations where useful.

### Pi RPC & Streaming Conventions
- Communication with Pi must strictly follow the JSONL RPC protocol (`{"type": "prompt", ...}`, `{"type": "get_state"}`).
- Handle Pi UI extension requests (`extension_ui_request`) non-blockingly, returning matching `extension_ui_response` objects with the correct `id`.
- Filter out internal RPC events (e.g. thinking deltas, tool-call JSON arguments) from raw transcript rendering unless explicitly requested.
- Keep diagnostic events logged via the built-in logging module.

---

## Git Conventions

### Branch Rules
- The `master` branch is the root release branch.
- Branch naming pattern: `<committer-first-name>/<github-issue-or-task>/<short-description>`
  - Example: `kevin/12-add-streaming-diagnostics`
- Never delete branches unless instructed.
- Do not commit or squash commits until instructed.

### Commit Message Standards (50/72 Rule)
Every commit message must adhere to the standard Git commit format:

1. **Subject Line**:
   - Maximum 50 characters.
   - Use the **imperative mood** (e.g., `Add session management`, `Fix popup sizing`, not `Added` or `Fixes`).
   - Capitalize the first word.
   - Do **not** end with a period or trailing punctuation.
2. **Body**:
   - Separate subject from body with a single blank line.
   - Wrap all body lines at **72 characters maximum**.
   - Explain **what** was changed and **why** (context/motivation), not just restating the diff.
   - Use bullet points (`-`) for multiple changes.

```
Summarize change in 50 characters or less

More detailed explanatory text wrapped at 72 characters. Explain the
problem that this commit is solving and why this approach was chosen.

- Detail specific sub-component changes.
- Note any configuration options or keymaps added or modified.
```

---

## GitHub Rules
- Never create or close PRs or otherwise interact with GitHub without explicit permission.
- Read issues using:
  ```bash
  gh issue view NUMBER --json number,title,body,state,stateReason,labels,assignees,author,createdAt,updatedAt,url,milestone,comments
  ```

---

## Safety Rules
- Never attempt to run anything destructive outside the project workspace.
- Never force push or push to remote repositories without explicit instruction.

