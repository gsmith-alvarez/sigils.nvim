# marks.nvim — Personal Fork Spec

> A personal fork of `markit.nvim` (itself a fork of `marks.nvim`), modernized for Neovim 0.12,
> with zero external dependencies and first-class `snacks.nvim` integration.

---

## Goals

- Drop all external dependencies (`plenary.nvim`, `pickme.nvim`)
- Replace timer-based sign rendering with event-driven updates
- Integrate directly with `snacks.picker` for picking
- Use `snacks.nvim` for notifications, preview, and picking
- Leverage 0.12 stdlib where it replaces prior workarounds
- Add mark annotations as a first-class feature
- Keep the codebase small enough to be personally maintainable

## Non-Goals

- General-purpose plugin for public distribution
- Bookmark groups system (cut entirely)
- Telescope / fzf-lua / pickme compatibility shims
- Neovim < 0.12 support

---

## Architecture

```
lua/marks/
  init.lua       -- setup(), public API surface
  signs.lua      -- extmark/sign rendering, event attachment
  state.lua      -- mark state, annotation storage, persistence
  nav.lua        -- next/prev navigation, cycling
  picker.lua     -- snacks.picker integration
  util.lua       -- shared helpers (git root, treesitter queries)
```

---

## Core Features

### Sign Column Rendering

**Problem with original:** Uses a `refresh_interval` timer (default 150ms) to poll and redraw
signs. This causes visual lag and unnecessary redraws.

**Implementation:** Use `nvim_buf_attach` with `on_lines` and `on_reload` callbacks to
invalidate and redraw signs precisely when buffer content changes. Use `nvim_buf_set_extmark`
with the `sign_text` and `sign_hl_group` fields for rendering.

**0.12 note:** The `MarkSet` autocommand event is now available natively, which fires when a
mark is set. Use this instead of polling to keep sign state in sync.

```lua
-- Trigger points for sign refresh
vim.api.nvim_create_autocmd("MarkSet", { ... })   -- mark placed
vim.api.nvim_buf_attach(buf, false, {
  on_lines = function(...) signs.refresh(buf) end, -- content changed
  on_reload = function(...) signs.refresh(buf) end, -- buffer reloaded
})
```

**Sign priority:** Mark signs must be assigned priorities that do not conflict with
`mini.diff` git signs. `mini.diff` uses priority 10 by default — mark signs should
sit above (e.g. lower=12, upper=14) so both are visible simultaneously in the sign column.

Supported builtin marks to optionally display: `.` `^` `<` `>` `'`

### Mark Navigation

Next/prev mark within a buffer, cycling at buffer boundaries (configurable).
Uses `vim.api.nvim_buf_get_mark` directly rather than maintaining shadow state.

```lua
nav.next(buf)   -- jump to next mark below cursor
nav.prev(buf)   -- jump to next mark above cursor
```

### Mark Annotations

The primary new feature over markit. Attach a text note to any named mark,
stored per-project and surfaced in the snacks.picker.

**Storage:** JSON file at `<project_root>/.nvim/mark_annotations.json`, ignored via
`.gitignore`. Falls back to `vim.fn.stdpath("data")` for files outside any project.

**Git root detection:** `vim.fs.root(0, ".git")` — native in 0.12, no shell-out needed.

**Schema:**

```json
{
  "relative/path/to/file.lua": {
    "a": "entry point for auth flow",
    "B": "upstream API ref — don't change signature"
  }
}
```

**UX:** When setting a mark with annotation mode enabled, a `vim.ui.input` prompt appears.
Can also be added/edited after the fact via `:Marks annotate`.

Aerial.nvim Integration (Structural Surfacing)

Problem with old spec: trouble.nvim surfaces marks as a flat list of errors or TODOs, stripping away the structural context of the file.

Implementation: Annotated marks are injected directly into the aerial.nvim document outline. sigials.nvim leverages Aerial's API to overlay custom extmarks/signs onto the symbol tree.

    Inline Indicators: When you open the Aerial window, any class, function, or method that contains a global mark will visually display its Sigial letter (e.g., [A]) and its custom annotation right next to the symbol name in the tree.

    The "Pinned" Scope: (Optional) Expose a custom Aerial backend or filter mode that collapses the outline to only show the branches of the code tree that currently hold a Sigial, giving you an instant, high-level map of your active working context.

    UX: This completely replaces the need for :Sigials quickfix. Your marks are now visible exactly where you already look to understand file structure, seamlessly merging project-level navigation with file-level semantics.

How this works under the hood

To build this, you won't need to rewrite Aerial. You just need to use Neovim's nvim_buf_set_extmark API targeting the Aerial window buffer.

When Aerial renders its tree, your sigials.nvim listens for that event and loops through your sigials.json state. If it finds a mark on line 42, and Aerial has a symbol spanning line 40-50, you slap a virtual text annotation (like <- [A] Main Loop) onto that line in the Aerial UI.

### Stale Mark Detection

When the snacks.picker opens, marks whose stored line no longer matches the file content
are flagged visually (e.g. dimmed entry, `[stale]` suffix). Does not auto-delete.
Stale marks are also reported in `:checkhealth nvim_config`.

### Project-Scoped Mark Isolation

Each project (git root) gets its own shada-adjacent namespace.
`vim.opt.shadafile` can be set per-project via `exrc` if desired — the plugin
respects this automatically since it reads from the active shada.

### Treesitter-Aware Mark Placement

Optional. `<leader>mF` (capital F) snaps the mark to the nearest enclosing
function or class node via treesitter, rather than the exact cursor line.

```lua
-- Uses vim.treesitter to find nearest named node
util.nearest_function_line(buf, cursor_row)
```

---

## snacks.nvim Integration

`snacks.nvim` is the single integration point for both picking and notifications.

### Mark Picker

```lua
-- Entry format:
-- [a] path/to/file.lua:42  | local function setup()    | "entry point"
picker.marks({ scope = "buffer" | "project" | "all" })
```

Uses `Snacks.picker.pick()` with a custom source. The preview pane shows the marked
line in full file context. Action keys:

- `<CR>` — jump to mark
- `<C-x>` — delete mark
- `<C-e>` — edit annotation inline

Stale marks rendered with a distinct highlight group in the picker list.

### Quickfix Export

```lua
picker.to_quickfix({ scope = "buffer" | "project" | "all" })
```

Populates the quickfix list and opens it. Feeds into Trouble if present.

### Notifications

```lua
-- On mark set
Snacks.notify("Mark `a` set", { level = "info", timeout = 1500 })

-- On mark deleted
Snacks.notify("Mark `a` deleted", { level = "warn", timeout = 1500 })

-- On stale mark jumped to
Snacks.notify("Mark `a` may be stale — line content changed", { level = "warn" })
```

Notifications are opt-in via config (`notify = true`).

---

## Config Integration

These are integration points specific to the existing nvim config structure.

### plugin-keymaps.lua

All marks keymaps are defined in `core/plugin-keymaps.lua` — the central keymap
registry — rather than inside the plugin itself. The plugin exposes a public API
(`marks.next()`, `marks.prev()`, `marks.pick()` etc.) and the config wires keymaps
externally, consistent with how all other plugins are configured.

### mini.clue Registration

The `<leader>m` keymap group is registered in `plugins/ui/mini-clue.lua` so that
key hints surface automatically:

```lua
{ mode = "n", keys = "<leader>m", desc = "Marks" },
```

### mini.diff Sign Priority Coexistence

`mini.diff` occupies sign priority 10 for git diff signs. Mark sign priorities are
explicitly set above this in config to ensure both are visible:

```lua
signs = {
  lower   = { text = "", hl = "MarkSignHL",         priority = 12 },
  upper   = { text = "", hl = "MarkSignUpperHL",    priority = 14 },
  builtin = { text = ".", hl = "MarkSignBuiltinHL", priority = 11 },
},
```

### health.lua Integration

A marks section is added to `nvim_config/health.lua` (`:checkhealth nvim_config`):

- Verify annotation storage directory exists and is writable
- Report count of stale marks detected across open buffers
- Confirm `snacks.nvim` is available for picker/notifications

---

## Configuration

```lua
require("marks").setup({
  -- Show these builtin marks in the sign column
  builtin_marks = { ".", "^" },

  -- Cycle at buffer boundaries when navigating
  cyclic = true,

  -- Show snacks.nvim notifications on mark operations
  notify = true,

  -- Prompt for annotation when setting a mark (can also annotate later)
  auto_annotate = false,

  -- Snap to treesitter node with <leader>mF
  treesitter_snap = true,

  -- Surface annotated marks in Trouble / quickfix alongside todo-comments
  trouble_integration = true,

  -- Sign appearance and priorities (must not conflict with mini.diff at 10)
  signs = {
    lower   = { text = "", hl = "MarkSignHL",         priority = 12 },
    upper   = { text = "", hl = "MarkSignUpperHL",    priority = 14 },
    builtin = { text = ".", hl = "MarkSignBuiltinHL", priority = 11 },
  },

  -- Filetypes/buftypes to ignore entirely
  excluded_filetypes = { "neo-tree", "lazy", "mason" },
  excluded_buftypes = { "nofile", "terminal", "prompt" },
})
```

---

## Commands

| Command                      | Description                                      |
| ---------------------------- | ------------------------------------------------ |
| `:Marks list [scope]`        | Open snacks.picker (scope: buffer, project, all) |
| `:Marks set [char]`          | Set mark (interactive if no char given)          |
| `:Marks toggle [char]`       | Toggle mark at cursor                            |
| `:Marks delete [scope/char]` | Delete mark(s)                                   |
| `:Marks annotate [char]`     | Add/edit annotation on a mark                    |
| `:Marks next`                | Jump to next mark in buffer                      |
| `:Marks prev`                | Jump to previous mark in buffer                  |
| `:Marks preview`             | Preview mark under cursor in float               |
| `:Marks quickfix [scope]`    | Send marks to quickfix / Trouble                 |

---

## Default Keymaps

All under `<leader>m`. Keymaps are defined in `core/plugin-keymaps.lua`, not in the plugin.
Can be skipped entirely with `keymaps = false` during setup.

| Key          | Action                                       |
| ------------ | -------------------------------------------- |
| `<leader>mm` | Open picker — all marks                      |
| `<leader>mM` | Open picker — buffer marks only              |
| `<leader>ms` | Set next available mark                      |
| `<leader>mt` | Toggle mark at cursor                        |
| `<leader>ma` | Annotate mark at cursor                      |
| `<leader>mF` | Set mark snapped to treesitter function node |
| `<leader>mj` | Next mark                                    |
| `<leader>mk` | Previous mark                                |
| `<leader>md` | Delete marks on current line                 |
| `<leader>mD` | Delete all marks in buffer                   |
| `<leader>mq` | Send all marks to quickfix / Trouble         |

---

## 0.12 API Usage Summary

| Feature                 | Old approach                         | 0.12 approach                         |
| ----------------------- | ------------------------------------ | ------------------------------------- |
| Sign rendering trigger  | `vim.loop.new_timer()` poll          | `MarkSet` autocmd + `nvim_buf_attach` |
| Git root detection      | `vim.fn.system("git rev-parse ...")` | `vim.fs.root(0, ".git")`              |
| List iteration          | Manual loops                         | `vim.iter()`                          |
| Path utilities          | `plenary.path`                       | `vim.fs.*`                            |
| JSON encode/decode      | `vim.fn.json_encode`                 | `vim.json.encode` / `vim.json.decode` |
| Async shell (if needed) | `plenary.job`                        | `vim.system()`                        |

---

## Dependencies

| Dependency        | Status      | Notes                                                    |
| ----------------- | ----------- | -------------------------------------------------------- |
| `snacks.nvim`     | Required    | Picker, notifications, preview — already in config       |
| `nvim-treesitter` | Optional    | Only for `treesitter_snap` — already in config           |
| `trouble.nvim`    | Optional    | Annotated marks to quickfix pipeline — already in config |
| `fzf-lua`         | **Removed** | Replaced by snacks.picker                                |
| `plenary.nvim`    | **Removed** | Replaced by 0.12 stdlib                                  |
| `pickme.nvim`     | **Removed** | Replaced by snacks.picker                                |

---

## Implementation Phases

**Phase 1 — Working fork**
Fork markit, strip `pickme` and `plenary`, wire `snacks.picker` directly, verify nothing breaks.

**Phase 2 — Modernize rendering**
Replace timer with `MarkSet` autocmd + `nvim_buf_attach`. Remove `refresh_interval` config.
Set explicit sign priorities for `mini.diff` coexistence.

**Phase 3 — Annotations**
Add annotation storage, `vim.ui.input` prompts, snacks.picker entry formatting with
annotation column. Wire `plugin-keymaps.lua` and `mini.clue` group registration.

**Phase 4 — Polish**
Stale mark detection, treesitter snap, Trouble/quickfix annotation pipeline,
`health.lua` section, final config surface cleanup.
